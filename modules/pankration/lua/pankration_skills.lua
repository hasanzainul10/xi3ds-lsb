-----------------------------------
-- XI: Forever Offline: Pankration, phase 4 (2026-12-12). Feral skills.
-- Retail (BG Wiki, Feral Skills Guide by Shoya): trade a soul plate and your soul reflector to an official screener
-- to add the plate's feral skill, for 1 jetton; the plate is used up. A skill costs 5-70 feral points (FP), and a
-- monster holds skills up to an FP capacity that rises with its level. Most skills gain a level every match, win or
-- lose, up to 50; skills with a number in their name, job skills, scroll skills and Ninja Tool Supply have no level.
-- A removed skill is gone until another plate teaches it. Innate skills can't be removed.
-- Ours, because retail never published them: the FP capacity (one formula for every family), 5 equipped slots (a
-- sixth with Zandjarl's extra slot service, !pitslot), what each skill does in a match and how strong it is, and the
-- extra slot's price. Plates only ever hold the 267 skills with a known FP cost (scripts/globals/pankration.lua), so
-- those are the ones with effects here. Job, scroll and dice skills can be taught but do nothing in the Pit yet.
-- The computer's stand-in monster has no skills; a bot trainer's monster brings its own (phase 5, pankration_bots.lua).
-----------------------------------
require('modules/module_utils')
-----------------------------------
-- No Module:new here: this file adds no overrides, and the server logs a module without any as an error.

xi = xi or {}
xi.pankration = xi.pankration or {}

-- FP capacity: FP_BASE + FP_PER_LEVEL * level, so 42 at level 1, 60 at level 10 and 140 at level 50.
xi.pankration.FP_BASE      = 40
xi.pankration.FP_PER_LEVEL = 2

-- Slots 1-5 are equipped and slot 6 innate. Slot 7 is the extra slot from Zandjarl's service.
xi.pankration.EQUIPPED_SLOTS = 5
xi.pankration.EXTRA_SLOT     = 7

-- Jettons: the screener's fee for adding a skill (retail), and the extra slot service (ours).
xi.pankration.TEACH_JETTONS      = 1
xi.pankration.EXTRA_SLOT_JETTONS = 5000

-- The highest skill level.
xi.pankration.SKILL_LEVEL_CAP = 50

-- How close to a screener !pitskills remove works, in yalms.
xi.pankration.SCREENER_DISTANCE = 6

-- A skill that levels works at SCALE_FLOOR percent of its full strength at level 0, and at full strength at the cap.
xi.pankration.SCALE_FLOOR = 50

-- Buffs from Instant skills last the round and this many seconds more.
xi.pankration.BUFF_GRACE_SECONDS = 10

-- The trainer bought the extra slot (one purchase covers every monster they raise).
xi.pankration.vars = xi.pankration.vars or {}
xi.pankration.vars.EXTRA_SLOT = '[Pankration]ExtraSlot'

-- Added effects on each Pit monster in a match, by mob ID.
xi.pankration.addedEffects = xi.pankration.addedEffects or {}

local function system(player, text)
    player:printToPlayer(text, xi.msg.channel.SYSTEM_3)
end

local function say(player, npc, text)
    player:printToPlayer(text, xi.msg.channel.SAY, npc:getPacketName())
end

local function sendMenu(player, menu)
    player:timer(50, function(p)
        -- (2026-12-18) made to fit the one chat packet a menu travels in (pankration_shop.lua fitMenu)
        p:customMenu(xi.pankration.fitMenu and xi.pankration.fitMenu(p, menu) or menu)
    end)
end

local function round(value)
    if value < 0 then
        return -math.floor(-value + 0.5)
    end

    return math.floor(value + 0.5)
end

-----------------------------------
-- What each skill does. Values are at full strength; names are xi.mod and xi.effect keys, read when a match starts.
-----------------------------------
local function mods(...)
    local list = {}
    local args = { ... }
    for i = 1, #args, 2 do
        table.insert(list, { args[i], args[i + 1] })
    end

    return { kind = 'mods', mods = list }
end

local function buff(effect, power)
    return { kind = 'buff', effect = effect, power = power }
end

local function status(effect, power, duration)
    return { kind = 'status', effect = effect, power = power, duration = duration }
end

local function damage(element, power, drain)
    return { kind = 'damage', element = element, power = power, drain = drain }
end

-- The chance an added effect lands on a hit, in percent.
xi.pankration.ADDED_EFFECT_CHANCE = 15

local fixedEffects =
{
    HP_MAX_50                      = mods('HP', 50),
    HP_MAX_BONUS                   = mods('HP', 150),
    HP_MAX_15PCT                   = mods('HPP', 15),
    HP_MAX_RATE_BONUS              = mods('HPP', 25),
    MP_MAX_50                      = mods('MP', 50),
    MP_MAX_BONUS                   = mods('MP', 100),
    MP_MAX_15PCT                   = mods('MPP', 15),
    MP_MAX_RATE_BONUS              = mods('MPP', 25),
    ATTACK_BONUS                   = mods('ATTP', 25),
    ATTACK_15PCT                   = mods('ATTP', 15),
    DEFENSE_BONUS                  = mods('DEFP', 25),
    DEFENSE_15PCT                  = mods('DEFP', 15),
    MAGIC_ATTACK_BONUS             = mods('MATT', 25),
    MAGIC_ATTACK_15PCT             = mods('MATT', 15),
    MAGIC_DEFENSE_BONUS            = mods('MDEF', 25),
    MAGIC_DEFENSE_15PCT            = mods('MDEF', 15),
    NEUTRAL_ATTACK_BONUS           = mods('MATT', 25),
    NEUTRAL_ATTACK_15PCT           = mods('MATT', 15),
    ACCURACY_BONUS                 = mods('ACC', 30),
    ACCURACY_15PCT                 = mods('ACC', 15),
    MAGIC_ACCURACY_BONUS           = mods('MACC', 30),
    MAGIC_ACCURACY_15PCT           = mods('MACC', 15),
    EVASION_BONUS                  = mods('EVA', 30),
    EVASION_15PCT                  = mods('EVA', 15),
    CRITICAL_HIT_RATE_BONUS        = mods('CRITHITRATE', 15),
    CRITICAL_HIT_RATE_10PCT        = mods('CRITHITRATE', 10),
    INTERRUPTION_RATE_BONUS        = mods('SPELLINTERRUPT', 40),
    INTERRUPTION_RATE_25PCT        = mods('SPELLINTERRUPT', 25),
    AUTO_REGEN                     = mods('REGEN', 10),
    AUTO_REGEN_5                   = mods('REGEN', 5),
    AUTO_REFRESH                   = mods('REFRESH', 8),
    AUTO_REFRESH_5                 = mods('REFRESH', 5),
    AUTO_REGAIN                    = mods('REGAIN', 50),
    AUTO_REGAIN_3                  = mods('REGAIN', 30),
    STORE_TP                       = mods('STORETP', 20),
    STORE_TP_10PCT                 = mods('STORETP', 10),
    DOUBLE_ATTACK                  = mods('DOUBLE_ATTACK', 25),
    DOUBLE_ATTACK_RATE_15PCT       = mods('DOUBLE_ATTACK', 15),
    TRIPLE_ATTACK                  = mods('TRIPLE_ATTACK', 20),
    TRIPLE_ATTACK_RATE_15PCT       = mods('TRIPLE_ATTACK', 15),
    SUBTLE_BLOW                    = mods('SUBTLE_BLOW', 25),
    SUBTLE_BLOW_RATE_15PCT         = mods('SUBTLE_BLOW', 15),
    ATTACK_SPEED_BONUS             = mods('HASTE_GEAR', 2500),
    ATTACK_SPEED_50                = mods('HASTE_GEAR', 500),
    MAGIC_CASTING_SPEED_BONUS      = mods('FASTCAST', 20),
    MAGIC_CASTING_SPEED_15PCT      = mods('FASTCAST', 15),
    DAMAGE_RESISTANCE_BONUS        = mods('DMGPHYS', -2000),
    DAMAGE_RESISTANCE_15PCT        = mods('DMGPHYS', -1500),
    MAGIC_DAMAGE_RESISTANCE_BONUS  = mods('DMGMAGIC', -2000),
    MAGIC_DAMAGE_RESISTANCE_15PCT  = mods('DMGMAGIC', -1500),
    BREATH_DAMAGE_RESISTANCE_BONUS = mods('DMGBREATH', -2000),
    BREATH_DAMAGE_RESISTANCE_15PCT = mods('DMGBREATH', -1500),

    INSTANT_PROTECT                = buff('PROTECT', 50),
    INSTANT_SHELL                  = buff('SHELL', 2000),
    INSTANT_HASTE                  = buff('HASTE', 1500),
    INSTANT_BLINK                  = buff('BLINK', 3),
    INSTANT_STONESKIN              = buff('STONESKIN', 200),
    INSTANT_PHALANX                = buff('PHALANX', 20),
    INSTANT_AQUAVEIL               = buff('AQUAVEIL', 3),
    INSTANT_BLAZE_SPIKES           = buff('BLAZE_SPIKES', 15),
    INSTANT_ICE_SPIKES             = buff('ICE_SPIKES', 15),
    INSTANT_SHOCK_SPIKES           = buff('SHOCK_SPIKES', 15),
    INSTANT_DREAD_SPIKES           = buff('DREAD_SPIKES', 50),

    POISONING_ATTACK               = status('POISON', 5, 60),
    SLEEP_ATTACK                   = status('SLEEP_I', 1, 20),
    PARALYZING_ATTACK              = status('PARALYSIS', 20, 60),
    BLINDING_ATTACK                = status('BLINDNESS', 20, 60),
    BINDING_ATTACK                 = status('BIND', 1, 20),
    SILENCING_ATTACK               = status('SILENCE', 1, 30),
    GRAVITY_ATTACK                 = status('WEIGHT', 25, 30),
    SLOWING_ATTACK                 = status('SLOW', 1500, 60),
    STUN_ATTACK                    = status('STUN', 1, 4),
    PETRIFYING_ATTACK              = status('PETRIFICATION', 1, 10),
    VIRAL_ATTACK                   = status('PLAGUE', 5, 60),
    CURSE_ATTACK                   = status('CURSE_I', 20, 60),
    AMNESIA_ATTACK                 = status('AMNESIA', 1, 30),
    DIA_ATTACK                     = status('DEFENSE_DOWN', 10, 60),
    BIO_ATTACK                     = status('ATTACK_DOWN', 10, 60),
    TERRORIZING_ATTACK             = status('TERROR', 1, 5),
    DISPELLING_ATTACK              = { kind = 'dispel' },
    DRAINING_ATTACK                = damage('DARK', 20, 'HP'),
    ASPIR_ATTACK                   = damage('DARK', 15, 'MP'),
    TP_DRAIN_ATTACK                = damage('DARK', 100, 'TP'),
}

local stats = { STR = true, DEX = true, VIT = true, AGI = true, INT = true, MND = true, CHR = true }

-- Skill names' elements, as xi.element keys and the start of their xi.mod keys.
local elements =
{
    FIRE = 'FIRE', ICE = 'ICE', WIND = 'WIND', EARTH = 'EARTH', LIGHTNING = 'THUNDER', WATER = 'WATER', LIGHT = 'LIGHT',
    DARKNESS = 'DARK',
}

local magicSkills =
{
    HEALING_MAGIC   = 'HEALING',
    DIVINE_MAGIC    = 'DIVINE',
    ENHANCING_MAGIC = 'ENHANCE',
    ENFEEBLING_MAGIC = 'ENFEEBLE',
    ELEMENTAL_MAGIC = 'ELEM',
    DARK_MAGIC      = 'DARK',
    SINGING         = 'SINGING',
    NINJUTSU        = 'NINJUTSU',
    SUMMONING_MAGIC = 'SUMMONING',
    BLUE_MAGIC      = 'BLUE',
}

local resists =
{
    POISON = 'POISONRES', SLEEP = 'SLEEPRES', BLIND = 'BLINDRES', SLOW = 'SLOWRES', PARALYSIS = 'PARALYZERES',
    BIND = 'BINDRES', SILENCE = 'SILENCERES', PETRIFICATION = 'PETRIFYRES', GRAVITY = 'GRAVITYRES', VIRUS = 'VIRUSRES',
}

local killers =
{
    UNDEAD = true, ARCANA = true, VERMIN = true, BIRD = true, AMORPH = true, LIZARD = true, AQUAN = true,
    PLANTOID = true, BEAST = true, DEMON = true, DRAGON = true,
}

-- The effect at full strength for a skill name, or nil for a skill with no effect in the Pit yet.
local function effectByName(name)
    if fixedEffects[name] then
        return fixedEffects[name]
    end

    local stat, kind = string.match(name, '^(%u%u%u)_(.+)$')
    if stat and stats[stat] then
        if kind == 'BONUS' then
            return mods(stat, 30)
        elseif kind == '25' then
            return mods(stat, 25)
        end
    end

    local family = string.match(name, '^(%u+)_KILLER$')
    if family and killers[family] then
        return mods(name, 10)
    end

    local resisted = string.match(name, '^RESIST_(%u+)$')
    if resisted and resists[resisted] then
        return mods(resists[resisted], 20)
    end

    local bar = string.match(name, '^INSTANT_(BAR%u+)$')
    if bar then
        return buff(bar, 60)
    end

    for prefix, modName in pairs(magicSkills) do
        if name == string.format('%s_BONUS', prefix) then
            return mods(modName, 30)
        elseif name == string.format('%s_SKILL_10PCT', prefix) then
            return mods(modName, 10)
        end
    end

    local strong, weak = string.match(name, '^(%u+)_BONUS_(%u+)_PENALTY$')
    if strong and elements[strong] and elements[weak] then
        return mods(string.format('%s_MEVA', elements[strong]), 30, string.format('%s_MEVA', elements[weak]), -30)
    end

    strong, weak = string.match(name, '^(%u+)_2_(%u+)_2$')
    if strong and elements[strong] and elements[weak] then
        return mods(string.format('%s_RES_RANK', elements[strong]), 2, string.format('%s_RES_RANK', elements[weak]), -2)
    end

    local element, rest = string.match(name, '^(%u+)_([%u%d_]+)$')
    if element and elements[element] then
        local key = elements[element]
        if rest == 'ATTACK_BONUS' then
            return mods(string.format('%s_MAB', key), 25)
        elseif rest == 'ATTACK_15PCT' then
            return mods(string.format('%s_MAB', key), 15)
        elseif rest == 'RESISTANCE_BONUS' then
            return mods(string.format('%s_MEVA', key), 40)
        elseif rest == 'RESISTANCE_2' then
            return mods(string.format('%s_RES_RANK', key), 2)
        end
    end

    local added, fixed = string.match(name, '^ADDITIONAL_(%u+)_DAMAGE(_?%d*)$')
    if added and elements[added] then
        return damage(elements[added], fixed == '_25' and 25 or 40)
    end

    return nil
end

-----------------------------------
-- Skill names, costs and levels
-----------------------------------
local skillNames = nil

xi.pankration.skillName = function(skillId)
    if not skillNames then
        skillNames = {}
        for name, id in pairs(xi.pankration.feralSkill) do
            skillNames[id] = name
        end
    end

    return skillNames[skillId]
end

-- The skill's FP cost, or nil for a skill no plate can teach (native only, or not known).
xi.pankration.skillCost = function(skillId)
    local entry = xi.data.pankration.feralSkills[skillId]
    if not entry or entry.fp <= 0 or entry.fp >= 99 then
        return nil
    end

    return entry.fp
end

-- Whether the skill gains levels (retail: all but numbered, job, scroll and Ninja Tool Supply skills).
xi.pankration.skillLevels = function(skillId)
    local name = xi.pankration.skillName(skillId)
    if not name or string.find(name, '%d') then
        return false
    end

    for _, prefix in ipairs({ 'MAIN_JOB_', 'SUPPORT_JOB_', 'JOB_TRAIT_', 'RESIST_' }) do
        if string.sub(name, 1, #prefix) == prefix then
            return false
        end
    end

    return string.sub(name, -8) ~= '_SCROLLS' and name ~= 'CORSAIR_DICE' and name ~= 'NINJA_TOOL_SUPPLY'
end

-- The skill's effect at its level (a copy, with every value scaled), or nil if it does nothing in the Pit yet.
xi.pankration.skillEffect = function(skillId, level)
    local name = xi.pankration.skillName(skillId)
    local full = name and effectByName(name)
    if not full then
        return nil
    end

    local percent = 100
    if xi.pankration.skillLevels(skillId) then
        local capped = math.max(0, math.min(level or 0, xi.pankration.SKILL_LEVEL_CAP))
        percent = xi.pankration.SCALE_FLOOR + (100 - xi.pankration.SCALE_FLOOR) * capped / xi.pankration.SKILL_LEVEL_CAP
    end

    local function scale(value)
        local scaled = round(value * percent / 100)
        if scaled == 0 and value ~= 0 then
            return value > 0 and 1 or -1
        end

        return scaled
    end

    local effect = { kind = full.kind, effect = full.effect, element = full.element, drain = full.drain, duration = full.duration }
    if full.mods then
        effect.mods = {}
        for _, entry in ipairs(full.mods) do
            table.insert(effect.mods, { entry[1], scale(entry[2]) })
        end
    end

    if full.power then
        effect.power = (full.kind == 'status') and full.power or scale(full.power)
    end

    if full.kind == 'status' or full.kind == 'dispel' or full.kind == 'damage' then
        effect.chance = scale(xi.pankration.ADDED_EFFECT_CHANCE)
    end

    return effect
end

xi.pankration.fpCapacity = function(level)
    return xi.pankration.FP_BASE + xi.pankration.FP_PER_LEVEL * (level or 0)
end

local function isEquippedSlot(slot)
    return slot <= xi.pankration.EQUIPPED_SLOTS or slot == xi.pankration.EXTRA_SLOT
end

-- FP the equipped skills use (innate skills cost nothing).
xi.pankration.fpUsed = function(skills)
    local used = 0
    for slot, skill in ipairs(skills or {}) do
        if isEquippedSlot(slot) and skill.skillId > 0 then
            used = used + (xi.pankration.skillCost(skill.skillId) or 0)
        end
    end

    return used
end

xi.pankration.hasExtraSlot = function(player)
    return player:getCharVar(xi.pankration.vars.EXTRA_SLOT) == 1
end

-- The slots a skill can be taught into, in order.
local function teachableSlots(player)
    local slots = {}
    for slot = 1, xi.pankration.EQUIPPED_SLOTS do
        table.insert(slots, slot)
    end

    if xi.pankration.hasExtraSlot(player) then
        table.insert(slots, xi.pankration.EXTRA_SLOT)
    end

    return slots
end

-- A full copy of the reflector's 7 slots, so a write never leaves a slot out.
local function copySkills(skills)
    local copy = {}
    for slot = 1, xi.pankration.FERAL_SLOTS do
        local skill = (skills or {})[slot] or {}
        copy[slot] = { skillId = skill.skillId or 0, level = skill.level or 0 }
    end

    return copy
end

local function displayName(skillId)
    return xi.pankration.enumName(xi.pankration.feralSkill, skillId)
end

-----------------------------------
-- Teaching: a soul plate and the official soul reflector, traded to an official screener
-----------------------------------
xi.pankration.teachSkill = function(player, npc, trade, plateSlot, officialSlot)
    if xi.pankration.matches[player:getID()] then
        say(player, npc, 'Your monster is in the cage right now. Come back after the gong.')
        return
    end

    local official = trade:getItem(officialSlot)
    local data     = official:getExData()
    local plate    = trade:getItem(plateSlot):getExData()
    local skillId  = plate.feralSkill or 0
    local cost     = xi.pankration.skillCost(skillId)
    if (data.poolId or 0) == 0 then
        say(player, npc, 'This reflector holds no monster. There is nothing to teach.')
        return
    end

    if not cost then
        say(player, npc, 'The image on this plate carries no skill I can teach.')
        return
    end

    local skills = copySkills(data.feralSkills)
    for _, skill in ipairs(skills) do
        if skill.skillId == skillId then
            say(player, npc, string.format('Your monster already knows %s.', displayName(skillId)))
            return
        end
    end

    local freeSlot = nil
    for _, slot in ipairs(teachableSlots(player)) do
        if not freeSlot and skills[slot].skillId == 0 then
            freeSlot = slot
        end
    end

    if not freeSlot then
        say(player, npc, 'Every slot your monster has is taken. Remove a skill first: !pitskills shows them.')
        return
    end

    local capacity = xi.pankration.fpCapacity(data.level)
    local used     = xi.pankration.fpUsed(skills)
    if used + cost > capacity then
        say(player, npc, string.format('%s needs %d feral points, and your monster has %d of %d free. It gains more as it levels.',
            displayName(skillId), cost, capacity - used, capacity))
        return
    end

    local owned = player:getCurrency('jetton')
    if owned < xi.pankration.TEACH_JETTONS then
        say(player, npc, string.format('My fee is %d jetton, and you have none.', xi.pankration.TEACH_JETTONS))
        return
    end

    local level = 0
    if xi.pankration.skillLevels(skillId) then
        level = math.min(xi.pankration.SKILL_LEVEL_CAP, math.max(1, math.floor((plate.level or 0) / xi.pankration.PLATE_LEVEL_DIVISOR)))
    end

    skills[freeSlot] = { skillId = skillId, level = level }
    trade:confirmItem(xi.item.SOUL_PLATE, 1)
    player:confirmTrade()
    official:setExData({ feralSkills = skills })
    player:delCurrency('jetton', xi.pankration.TEACH_JETTONS)

    say(player, npc, string.format('Your monster learned %s in slot %d. It uses %d of %d feral points now.',
        displayName(skillId), freeSlot, used + cost, capacity))

    if not xi.pankration.skillEffect(skillId, level) then
        system(player, string.format('%s does nothing in the Pit yet.', displayName(skillId)))
    end
end

-----------------------------------
-- Skills in a match (called by pankration_match.lua)
-----------------------------------
local healthMods = { HP = true, HPP = true, MP = true, MPP = true }

-- Puts one monster's skills on it. Returns what has to be taken off again: { mods = {...}, buffs = {...} }.
local function applySkills(mob, skills)
    local applied = { mods = {}, buffs = {} }
    mob:setMobMod(xi.mobMod.ADD_EFFECT, 0)

    local added  = {}
    local health = false
    for _, skill in ipairs(skills or {}) do
        local effect = skill.skillId > 0 and xi.pankration.skillEffect(skill.skillId, skill.level)
        if effect and effect.kind == 'mods' then
            for _, entry in ipairs(effect.mods) do
                mob:addMod(xi.mod[entry[1]], entry[2])
                table.insert(applied.mods, entry)
                health = health or healthMods[entry[1]] == true
            end
        elseif effect and effect.kind == 'buff' then
            mob:addStatusEffect(xi.effect[effect.effect],
            {
                power    = effect.power,
                duration = xi.pankration.ROUND_SECONDS + xi.pankration.BUFF_GRACE_SECONDS,
                origin   = mob,
            })
            table.insert(applied.buffs, effect.effect)
        elseif effect then
            table.insert(added, effect)
        end
    end

    if health then
        mob:updateHealth()
        mob:setHP(mob:getMaxHP())
        mob:setMP(mob:getMaxMP())
    end

    if #added > 0 then
        xi.pankration.addedEffects[mob:getID()] = added
        mob:setMobMod(xi.mobMod.ADD_EFFECT, 1)
    end

    return applied
end

local function removeSkills(mobId, applied)
    xi.pankration.addedEffects[mobId] = nil

    local mob = GetMobByID(mobId)
    if not mob or not applied then
        return
    end

    local health = false
    for _, entry in ipairs(applied.mods) do
        mob:delMod(xi.mod[entry[1]], entry[2])
        health = health or healthMods[entry[1]] == true
    end

    for _, effectName in ipairs(applied.buffs) do
        mob:delStatusEffect(xi.effect[effectName])
    end

    mob:setMobMod(xi.mobMod.ADD_EFFECT, 0)
    if health then
        mob:updateHealth()
    end
end

-- Your monster's skills, and from phase 5 a bot trainer's monster's (opponent.feralSkills; the computer's has none).
xi.pankration.onSkillsStart = function(match, data, opponent)
    match.skills = {}

    local ally = GetMobByID(match.allyId)
    local foe  = GetMobByID(match.foeId)
    if foe then
        match.skills.foe = applySkills(foe, opponent and opponent.feralSkills)
    end

    if ally then
        match.skills.ally = applySkills(ally, data.feralSkills)
    end
end

-- Takes the skills off both monsters (the cage slots are reused) and levels yours. Returns a line for the trainer.
xi.pankration.onSkillsEnd = function(match, player)
    local applied = match.skills or {}
    removeSkills(match.allyId, applied.ally)
    removeSkills(match.foeId, applied.foe)
    match.skills = nil

    -- In the special ladder's bare hands weeks (pankration_special.lua) only the innate skill fought.
    return xi.pankration.growReflectorSkills(player, match.allyName, match.bare and xi.pankration.INNATE_SLOT or nil)
end

-- Levels the feral skills on the trainer's official reflector after a match (only the one in onlySlot, if given).
-- Returns a line for them, or nil. (A co-op rival's monster grows the same way, pankration_match.lua.)
xi.pankration.growReflectorSkills = function(player, monsterName, onlySlot)
    local item = player and player:findItem(xi.item.OFFICIAL_SOUL_REFLECTOR)
    local data = item and item:getExData()
    if not data or (data.poolId or 0) == 0 then
        return nil
    end

    local skills = copySkills(data.feralSkills)
    local grew   = 0
    for slot, skill in ipairs(skills) do
        if
            (not onlySlot or slot == onlySlot) and
            skill.skillId > 0 and
            skill.level < xi.pankration.SKILL_LEVEL_CAP and
            xi.pankration.skillLevels(skill.skillId)
        then
            skill.level = skill.level + 1
            grew = grew + 1
        end
    end

    if grew == 0 then
        return nil
    end

    item:setExData({ feralSkills = skills })

    return string.format('%d of %s\'s feral skills gained a level. !pitskills shows them.', grew, monsterName)
end

-----------------------------------
-- Added effects on a Pit monster's hits (the core calls this for mobs with the ADD_EFFECT mob mod)
-----------------------------------
xi.pankration.runAddedEffect = function(mob, target, effect)
    if effect.kind == 'status' then
        return xi.combat.action.executeAddEffectEnfeeblement(mob, target,
        {
            chance   = effect.chance,
            effectId = xi.effect[effect.effect],
            power    = effect.power,
            duration = effect.duration,
        })
    elseif effect.kind == 'dispel' then
        return xi.combat.action.executeAddEffectDispel(mob, target, { chance = effect.chance })
    end

    local params =
    {
        chance         = effect.chance,
        basePower      = effect.power,
        attackType     = xi.attackType.MAGICAL,
        magicalElement = xi.element[effect.element],
        canResist      = true,
        lowestResist   = 0.5,
    }

    if effect.drain then
        params[string.format('drain%s', effect.drain)] = true
        params.animation = xi.subEffect[string.format('%s_DRAIN', effect.drain)]
    end

    return xi.combat.action.executeAddEffectDamage(mob, target, params)
end

xi.zones = xi.zones or {}
xi.zones.The_Colosseum = xi.zones.The_Colosseum or {}
xi.zones.The_Colosseum.mobs = xi.zones.The_Colosseum.mobs or {}
xi.zones.The_Colosseum.mobs[xi.pankration.PIT_MONSTER] = xi.zones.The_Colosseum.mobs[xi.pankration.PIT_MONSTER] or {}
xi.zones.The_Colosseum.mobs[xi.pankration.PIT_MONSTER].onAdditionalEffect = function(mob, target, damageDealt)
    local list = xi.pankration.addedEffects[mob:getID()]
    if not list or #list == 0 then
        return 0, 0, 0
    end

    return xi.pankration.runAddedEffect(mob, target, list[math.randomInt(1, #list)])
end

-----------------------------------
-- !pitskills: list your monster's skills, or remove one by a screener
-----------------------------------
xi.pankration.skillLines = function(player, data)
    local lines  = {}
    local skills = copySkills(data.feralSkills)
    for slot, skill in ipairs(skills) do
        if skill.skillId > 0 then
            local where = string.format('Slot %d', slot)
            if slot == xi.pankration.INNATE_SLOT then
                where = 'Innate'
            elseif slot == xi.pankration.EXTRA_SLOT then
                where = 'Extra slot'
            end

            local parts = { string.format('%s: %s', where, displayName(skill.skillId)) }
            local cost  = xi.pankration.skillCost(skill.skillId)
            if cost and isEquippedSlot(slot) then
                table.insert(parts, string.format('%d FP', cost))
            end

            if xi.pankration.skillLevels(skill.skillId) then
                table.insert(parts, string.format('level %d', skill.level))
            end

            if not xi.pankration.skillEffect(skill.skillId, skill.level) then
                table.insert(parts, 'no effect in the Pit yet')
            end

            table.insert(lines, string.format('%s.', table.concat(parts, ', ')))
        end
    end

    local slotCount = #teachableSlots(player)
    table.insert(lines, string.format('Feral points: %d of %d used, across %d skill slots.',
        xi.pankration.fpUsed(skills), xi.pankration.fpCapacity(data.level), slotCount))

    return lines
end

local function nearScreener(player)
    if player:getZoneID() ~= xi.zone.THE_COLOSSEUM then
        return false
    end

    for _, name in ipairs(xi.pankration.screeners) do
        local screener = player:getZone():queryEntitiesByName(name)[1]
        if screener and player:checkDistance(screener) <= xi.pankration.SCREENER_DISTANCE then
            return true
        end
    end

    return false
end

local function removeSkill(player, slot, skillId)
    local item = player:findItem(xi.item.OFFICIAL_SOUL_REFLECTOR)
    local data = item and item:getExData()
    if not data or xi.pankration.matches[player:getID()] then
        return
    end

    local skills = copySkills(data.feralSkills)
    if skills[slot].skillId ~= skillId then
        return
    end

    skills[slot] = { skillId = 0, level = 0 }
    item:setExData({ feralSkills = skills })
    system(player, string.format('%s is gone from slot %d.', displayName(skillId), slot))
end

local skillsCommand = {}
skillsCommand.cmdprops = { permission = 0, parameters = 'ss' }

skillsCommand.onTrigger = function(player, actionArg, slotArg)
    local item = player:findItem(xi.item.OFFICIAL_SOUL_REFLECTOR)
    local data = item and item:getExData()
    if not data or (data.poolId or 0) == 0 then
        system(player, 'You have no official soul reflector with you.')
        return
    end

    if string.lower(actionArg or '') ~= 'remove' then
        for _, line in ipairs(xi.pankration.skillLines(player, data)) do
            system(player, line)
        end

        system(player, 'To add a skill, trade a soul plate and this reflector to an official screener. To remove one: !pitskills remove <slot>, by a screener.')
        return
    end

    local slot = tonumber(slotArg or '')
    local skills = copySkills(data.feralSkills)
    if not slot or not skills[slot] or not isEquippedSlot(slot) then
        system(player, string.format('Usage: !pitskills remove <slot>, with a slot from 1 to %d, or %d for the extra slot. The innate skill stays.',
            xi.pankration.EQUIPPED_SLOTS, xi.pankration.EXTRA_SLOT))
        return
    end

    local skillId = skills[slot].skillId
    if skillId == 0 then
        system(player, string.format('Slot %d is empty.', slot))
        return
    end

    if not nearScreener(player) then
        system(player, 'Stand by an official screener in The Colosseum to remove a skill.')
        return
    end

    if xi.pankration.matches[player:getID()] then
        system(player, 'Finish your match first.')
        return
    end

    sendMenu(player,
    {
        title   = string.format('Remove %s? Only another plate can teach it again.', displayName(skillId)),
        options =
        {
            { 'Remove it', function(p)
                removeSkill(p, slot, skillId)
            end },
            { 'Keep it', function(p)
            end },
        },
    })
end

xi.module.registerCommand('pitskills', skillsCommand)

-----------------------------------
-- Pit service: !pitslot, an extra feral skill slot from Zandjarl
-----------------------------------
local slotCommand = {}
slotCommand.cmdprops = { permission = 0, parameters = '' }

slotCommand.onTrigger = function(player)
    if xi.pankration.hasExtraSlot(player) then
        system(player, 'You already have the extra slot. It works for every monster you raise.')
        return
    end

    local zandjarl = nil
    if player:getZoneID() == xi.zone.THE_COLOSSEUM then
        zandjarl = player:getZone():queryEntitiesByName('Zandjarl')[1]
    end

    if not zandjarl or player:checkDistance(zandjarl) > xi.pankration.BUY_BACK_DISTANCE then
        system(player, string.format('Stand by Zandjarl in The Colosseum. The extra feral skill slot costs %d jettons.', xi.pankration.EXTRA_SLOT_JETTONS))
        return
    end

    local owned = player:getCurrency('jetton')
    if owned < xi.pankration.EXTRA_SLOT_JETTONS then
        system(player, string.format('That costs %d jettons, and you have %d.', xi.pankration.EXTRA_SLOT_JETTONS, owned))
        return
    end

    player:delCurrency('jetton', xi.pankration.EXTRA_SLOT_JETTONS)
    player:setCharVar(xi.pankration.vars.EXTRA_SLOT, 1)
    system(player, string.format('Zandjarl took %d jettons. Your monsters can now hold a sixth skill, in slot %d, within their feral points. You have %d jettons left.',
        xi.pankration.EXTRA_SLOT_JETTONS, xi.pankration.EXTRA_SLOT, owned - xi.pankration.EXTRA_SLOT_JETTONS))
end

xi.module.registerCommand('pitslot', slotCommand)
