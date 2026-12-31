-----------------------------------
-- Squad Summoners, the full job (2026-11-24, Hurami: "yes go ahead"); F13 player-like Summoner (2026-11-25)
--
-- Used by squad.lua (petTick in a fight, the idle tick, restTick), squad_logic.lua (party chat) and gambits_squad.lua
-- (the Gambits Summoner section). Everything is pcall'd by the callers: a fault here never stops a mate.
--
-- What a squad Summoner pays, like a player Summoner on this server (F13):
--   * summoning: the summon spell's MP (Carbuncle 5, the elementals 7, Fenrir 15), charged when the summon succeeds;
--     eligibility (level, pact, a zone that allows pets, not resting) and the cost are checked BEFORE an avatar is
--     released for a switch. Still instant (no 5 s cast, cannot be interrupted): the one difference left.
--   * keeping it out: perpetuation, charged by the map server every regen tick by the player's own rule
--     (status_effect_container.cpp + utils/avatar_perpetuation.h; xi_map marker SquadSmnEngine), with the mate's own
--     gear and Refresh; at 0 MP the avatar leaves, as a player's does.
--   * Blood Pacts: the player's check (xi.job_utils.summoner.canUseBloodPact: the avatar not asleep or stunned, MP >= the
--     pact's base cost) and the player's deduction (onUseBloodPact, Blood Boon included). The recast (the ability's 60 s
--     minus BP Delay / BP Delay II gear, at most 30 s) starts only when the pact really went off (S.onPactDone, from an
--     override of onUseBloodPact). A pact that did not go (not queued, out of range, the avatar busy) costs no MP and is
--     tried again after 5, 10, 15 s. Left out: merits (a mate has none) and Avatar's Favor's recast cut.
--   * resting: the avatar is released before the mate sits down, and none is called while it rests.
--   * the avatar's own monster TP moves are off (petutils.cpp; also setMobAbilityEnabled(false) here for an older
--     xi_map): only the mate's Blood Pacts, as with a player's avatar. Its melee is unchanged.
--
-- What you decide per mate (Gambits, Summoner section; char vars on you):
--   SQUAD_AVATAR_<mate>   avatar: 0 Auto (weakness), 1-8 and 11 that avatar, 9 Keep the current one (never switches by itself)
--   SQUAD_SMN_<mate>      settings (S.packSettings): normal attacks, Rage and Ward mode, between pulls, support out of
--                         combat, whether pact rules may switch the avatar
--   SQUAD_SMNR_<mate>_<n> pact rules 1-8 in order (S.encodeRule): "use PACT on TARGET when COND, in combat / out of
--                         combat / both", optionally protected (its MP is kept for it)
-- One intent per mate at a time (switch to the avatar a pact needs -> wait for the Blood Pact timer -> use it), with
-- clear cancellation (its condition is gone, 30 s, the avatar cannot be called or paid for, you order something, it
-- rests). Rules choose in order; the job's built-in wards / Rage only run for a kind of pact the mate has NO rules for,
-- so default and custom logic never decide the same thing at once. A mate without settings or rules behaves as before,
-- with the costs above.
-- Manual orders (party chat "Ayame Garuda" / "release" / "auto", !squad avatar) stay: an order wins for
-- S.MANUAL_SECONDS (rules that need another avatar wait, Auto does not switch); "release" keeps the avatar away for
-- S.RELEASE_SECONDS; "auto" goes back to Auto with a hold, so the order is not undone at once.
-- Several SMN mates: a Ward buff is reserved on you (the group) by the one mate on its way to it.
-----------------------------------
local S = {}

-- [SQUAD_AVATAR value] = avatar. 9 and 10 were taken (S.KEEP, S.NONE) before Diabolos came (2026-12-21), so he is 11: walk
-- S.ORDER, never ipairs(S.AVATARS)
S.AVATARS = { 'CARBUNCLE', 'IFRIT', 'TITAN', 'LEVIATHAN', 'GARUDA', 'SHIVA', 'RAMUH', 'FENRIR', [11] = 'DIABOLOS' }
S.ORDER   = { 'CARBUNCLE', 'IFRIT', 'TITAN', 'LEVIATHAN', 'GARUDA', 'SHIVA', 'RAMUH', 'FENRIR', 'DIABOLOS' }
S.KEEP    = 9 -- SQUAD_AVATAR value: keep the current avatar
-- (2026-11-30, the owner: "an avatar always out feels like a waste of MP") SQUAD_AVATAR value: no avatar of its own; one is
-- called only for a pact (a rule's) and released when that pact is done (summon, pact, release)
S.NONE    = 10
S.LEVEL   = { CARBUNCLE = 1, IFRIT = 10, TITAN = 10, LEVIATHAN = 10, GARUDA = 10, SHIVA = 10, RAMUH = 10, FENRIR = 60,
              DIABOLOS = 60 }
S.ELEMENT = { CARBUNCLE = 'LIGHT', IFRIT = 'FIRE', TITAN = 'EARTH', LEVIATHAN = 'WATER', GARUDA = 'WIND', SHIVA = 'ICE',
              RAMUH = 'THUNDER', FENRIR = 'DARK', DIABOLOS = 'DARK' }
S.ASTRAL  = { CARBUNCLE = 'SEARING_LIGHT', IFRIT = 'INFERNO', TITAN = 'EARTHEN_FURY', LEVIATHAN = 'TIDAL_WAVE',
              GARUDA = 'AERIAL_BLAST', SHIVA = 'DIAMOND_DUST', RAMUH = 'JUDGMENT_BOLT', FENRIR = 'HOWLING_MOON',
              DIABOLOS = 'RUINOUS_OMEN' }
-- the summon spell's MP (spell_list.sql) when GetSpell cannot be read
S.SUMMON_MP = { CARBUNCLE = 5, IFRIT = 7, TITAN = 7, LEVIATHAN = 7, GARUDA = 7, SHIVA = 7, RAMUH = 7, FENRIR = 15,
                DIABOLOS = 15 }

S.WARD_SECONDS    = 60  -- the base Blood Pact recast when the ability cannot be read
S.SWAP_SECONDS    = 45  -- no switch by itself within this long of the last one (Auto, the Summoner section's own rules; not a Rule Set's pact)
S.FIXED_HOLD      = 10  -- (2026-11-28) a fixed avatar: after it is called (or back), a buff may borrow another this soon
S.RELEASE_SECONDS = 60
S.MANUAL_SECONDS  = 300
S.PENDING_SECONDS = 6   -- a dispatched pact that has not gone off in this long did not go
S.RETRY_STEP      = 5   -- retry after 5, 10, 15 s
S.RETRY_MAX       = 15
S.INTENT_SECONDS  = 30
S.IDLE_RELEASE    = 8   -- seconds out of combat before "release between pulls"
S.TICK_SECONDS    = 3   -- the regen tick (upkeep planning)
S.MAX_RULES       = 8

-- Every pact the mate can be told to use, in a FIXED order (rules store the position: append only, never reorder).
-- { avatar, kind (rage | ward | astral), level, aim (enemy | single | party), effect = the status it gives or takes }
S.PACT_LIST =
{
    'POISON_NAILS', 'METEORITE', 'HEALING_RUBY', 'HEALING_RUBY_II', 'SHINING_RUBY', 'GLITTERING_RUBY', 'SEARING_LIGHT',
    'PUNCH', 'BURNING_STRIKE', 'DOUBLE_PUNCH', 'FLAMING_CRUSH', 'CRIMSON_HOWL', 'INFERNO',
    'ROCK_THROW', 'ROCK_BUSTER', 'MEGALITH_THROW', 'MOUNTAIN_BUSTER', 'EARTHEN_WARD', 'EARTHEN_FURY',
    'BARRACUDA_DIVE', 'TAIL_WHIP', 'SPINNING_DIVE', 'SPRING_WATER', 'SLOWGA', 'TIDAL_WAVE',
    'CLAW', 'PREDATOR_CLAWS', 'WHISPERING_WIND', 'HASTEGA', 'AERIAL_ARMOR', 'AERIAL_BLAST',
    'AXE_KICK', 'DOUBLE_SLAP', 'RUSH', 'FROST_ARMOR', 'DIAMOND_DUST',
    'SHOCK_STRIKE', 'THUNDERSPARK', 'CHAOTIC_STRIKE', 'ROLLING_THUNDER', 'LIGHTNING_ARMOR', 'JUDGMENT_BOLT',
    'MOONLIT_CHARGE', 'CRESCENT_FANG', 'ECLIPSE_BITE', 'LUNAR_CRY', 'ECLIPTIC_HOWL', 'ECLIPTIC_GROWL', 'HOWLING_MOON',
    -- (2026-11-30, magic bursts) the avatars' elemental magic pacts (appended: never reorder)
    'FIRE_II', 'FIRE_IV', 'STONE_II', 'STONE_IV', 'WATER_II', 'WATER_IV', 'AERO_II', 'AERO_IV', 'BLIZZARD_II', 'BLIZZARD_IV',
    'THUNDER_II', 'THUNDER_IV',
    -- (2026-12-21) Diabolos (appended).
    'CAMISADO', 'SOMNOLENCE', 'NIGHTMARE', 'NOCTOSHIELD', 'DREAM_SHROUD', 'NETHER_BLAST', 'ULTIMATE_TERROR', 'RUINOUS_OMEN',
    -- (2026-12-21) the rest of the era's pacts (appended)
    'LUNAR_ROAR', 'SLEEPGA', 'METEOR_STRIKE', 'GEOCRUSH', 'GRAND_FALL', 'WIND_BLADE', 'HEAVENLY_STRIKE', 'THUNDERSTORM',
}

S.PACTS =
{
    POISON_NAILS    = { 'CARBUNCLE', 'rage', 5, 'enemy' },
    METEORITE       = { 'CARBUNCLE', 'rage', 55, 'enemy' },
    HEALING_RUBY    = { 'CARBUNCLE', 'ward', 1, 'single' },
    HEALING_RUBY_II = { 'CARBUNCLE', 'ward', 65, 'party' },
    SHINING_RUBY    = { 'CARBUNCLE', 'ward', 24, 'party', effect = 'SHINING_RUBY' },
    GLITTERING_RUBY = { 'CARBUNCLE', 'ward', 44, 'party' },
    SEARING_LIGHT   = { 'CARBUNCLE', 'astral', 1, 'enemy' },
    PUNCH           = { 'IFRIT', 'rage', 1, 'enemy' },
    BURNING_STRIKE  = { 'IFRIT', 'rage', 23, 'enemy' },
    DOUBLE_PUNCH    = { 'IFRIT', 'rage', 30, 'enemy' },
    FLAMING_CRUSH   = { 'IFRIT', 'rage', 70, 'enemy' },
    CRIMSON_HOWL    = { 'IFRIT', 'ward', 38, 'party', effect = 'WARCRY' },
    INFERNO         = { 'IFRIT', 'astral', 1, 'enemy' },
    ROCK_THROW      = { 'TITAN', 'rage', 1, 'enemy' },
    ROCK_BUSTER     = { 'TITAN', 'rage', 21, 'enemy' },
    MEGALITH_THROW  = { 'TITAN', 'rage', 35, 'enemy' },
    MOUNTAIN_BUSTER = { 'TITAN', 'rage', 70, 'enemy' },
    EARTHEN_WARD    = { 'TITAN', 'ward', 46, 'party', effect = 'STONESKIN' },
    EARTHEN_FURY    = { 'TITAN', 'astral', 1, 'enemy' },
    BARRACUDA_DIVE  = { 'LEVIATHAN', 'rage', 1, 'enemy' },
    TAIL_WHIP       = { 'LEVIATHAN', 'rage', 26, 'enemy' },
    SPINNING_DIVE   = { 'LEVIATHAN', 'rage', 70, 'enemy' },
    SPRING_WATER    = { 'LEVIATHAN', 'ward', 47, 'party' },
    SLOWGA          = { 'LEVIATHAN', 'ward', 33, 'enemy', effect = 'SLOW' },
    TIDAL_WAVE      = { 'LEVIATHAN', 'astral', 1, 'enemy' },
    CLAW            = { 'GARUDA', 'rage', 1, 'enemy' },
    PREDATOR_CLAWS  = { 'GARUDA', 'rage', 70, 'enemy' },
    WHISPERING_WIND = { 'GARUDA', 'ward', 36, 'party' },
    HASTEGA         = { 'GARUDA', 'ward', 48, 'party', effect = 'HASTE' },
    AERIAL_ARMOR    = { 'GARUDA', 'ward', 25, 'party', effect = 'BLINK' },
    AERIAL_BLAST    = { 'GARUDA', 'astral', 1, 'enemy' },
    AXE_KICK        = { 'SHIVA', 'rage', 1, 'enemy' },
    DOUBLE_SLAP     = { 'SHIVA', 'rage', 50, 'enemy' },
    RUSH            = { 'SHIVA', 'rage', 70, 'enemy' },
    FROST_ARMOR     = { 'SHIVA', 'ward', 28, 'party', effect = 'ICE_SPIKES' },
    DIAMOND_DUST    = { 'SHIVA', 'astral', 1, 'enemy' },
    SHOCK_STRIKE    = { 'RAMUH', 'rage', 1, 'enemy' },
    THUNDERSPARK    = { 'RAMUH', 'rage', 19, 'enemy' },
    CHAOTIC_STRIKE  = { 'RAMUH', 'rage', 70, 'enemy' },
    ROLLING_THUNDER = { 'RAMUH', 'ward', 31, 'party', effect = 'ENTHUNDER' },
    LIGHTNING_ARMOR = { 'RAMUH', 'ward', 42, 'party', effect = 'SHOCK_SPIKES' },
    JUDGMENT_BOLT   = { 'RAMUH', 'astral', 1, 'enemy' },
    MOONLIT_CHARGE  = { 'FENRIR', 'rage', 5, 'enemy' },
    CRESCENT_FANG   = { 'FENRIR', 'rage', 10, 'enemy' },
    ECLIPSE_BITE    = { 'FENRIR', 'rage', 65, 'enemy' },
    LUNAR_CRY       = { 'FENRIR', 'ward', 21, 'enemy', effect = 'ACCURACY_DOWN' },
    ECLIPTIC_HOWL   = { 'FENRIR', 'ward', 54, 'party', effect = 'ACCURACY_BOOST' },
    ECLIPTIC_GROWL  = { 'FENRIR', 'ward', 43, 'party' },
    HOWLING_MOON    = { 'FENRIR', 'astral', 1, 'enemy' },
    -- (2026-11-30, magic bursts) elemental magic pacts (abilities.sql levels; they can magic burst: canMagicBurst in their
    -- pet scripts)
    FIRE_II         = { 'IFRIT', 'rage', 10, 'enemy', element = 'FIRE' },
    FIRE_IV         = { 'IFRIT', 'rage', 60, 'enemy', element = 'FIRE' },
    STONE_II        = { 'TITAN', 'rage', 10, 'enemy', element = 'EARTH' },
    STONE_IV        = { 'TITAN', 'rage', 60, 'enemy', element = 'EARTH' },
    WATER_II        = { 'LEVIATHAN', 'rage', 10, 'enemy', element = 'WATER' },
    WATER_IV        = { 'LEVIATHAN', 'rage', 60, 'enemy', element = 'WATER' },
    AERO_II         = { 'GARUDA', 'rage', 10, 'enemy', element = 'WIND' },
    AERO_IV         = { 'GARUDA', 'rage', 60, 'enemy', element = 'WIND' },
    BLIZZARD_II     = { 'SHIVA', 'rage', 10, 'enemy', element = 'ICE' },
    BLIZZARD_IV     = { 'SHIVA', 'rage', 60, 'enemy', element = 'ICE' },
    THUNDER_II      = { 'RAMUH', 'rage', 10, 'enemy', element = 'THUNDER' },
    THUNDER_IV      = { 'RAMUH', 'rage', 60, 'enemy', element = 'THUNDER' },
    CAMISADO        = { 'DIABOLOS', 'rage', 1, 'enemy' },
    SOMNOLENCE      = { 'DIABOLOS', 'ward', 20, 'enemy', effect = 'WEIGHT' },
    NIGHTMARE       = { 'DIABOLOS', 'ward', 29, 'enemy', effect = 'SLEEP_I' },
    ULTIMATE_TERROR = { 'DIABOLOS', 'ward', 37, 'enemy' },
    NOCTOSHIELD     = { 'DIABOLOS', 'ward', 49, 'party', effect = 'PHALANX' },
    DREAM_SHROUD    = { 'DIABOLOS', 'ward', 56, 'party', effect = 'MAGIC_ATK_BOOST' },
    NETHER_BLAST    = { 'DIABOLOS', 'rage', 65, 'enemy' },
    RUINOUS_OMEN    = { 'DIABOLOS', 'astral', 1, 'enemy' },
    LUNAR_ROAR      = { 'FENRIR', 'ward', 32, 'enemy' },
    SLEEPGA         = { 'SHIVA', 'ward', 39, 'enemy', effect = 'SLEEP_I' },
    -- (merit: the pact's own merit must be bought, S.merited)
    METEOR_STRIKE   = { 'IFRIT', 'rage', 75, 'enemy', merit = true },
    GEOCRUSH        = { 'TITAN', 'rage', 75, 'enemy', merit = true },
    GRAND_FALL      = { 'LEVIATHAN', 'rage', 75, 'enemy', merit = true },
    WIND_BLADE      = { 'GARUDA', 'rage', 75, 'enemy', merit = true },
    HEAVENLY_STRIKE = { 'SHIVA', 'rage', 75, 'enemy', merit = true },
    THUNDERSTORM    = { 'RAMUH', 'rage', 75, 'enemy', merit = true },
}

-- (2026-11-30) "Burst pact": a Rule Set pact rule named BURST (the engine sends ability 0). The magic pact for an element the
-- open skillchain window takes (xi.combat.magicBurst.getMagicBurstTier), II below level 60, IV from it; the avatar that is
-- out first, so no switch is paid when it fits
S.BURST = 'BURST'
S.BURST_ORDER = { 'FIRE', 'ICE', 'WIND', 'EARTH', 'THUNDER', 'WATER' }
S.BURST_PACTS = { FIRE = { 'FIRE_II', 'FIRE_IV' }, EARTH = { 'STONE_II', 'STONE_IV' }, WATER = { 'WATER_II', 'WATER_IV' },
                  WIND = { 'AERO_II', 'AERO_IV' }, ICE = { 'BLIZZARD_II', 'BLIZZARD_IV' }, THUNDER = { 'THUNDER_II', 'THUNDER_IV' } }

-- (2026-12-21, the owner: Carbuncle and Diabolos should count for a weakness too) the Rage pacts of an element's damage, for
-- the Weakness pact (element) and for Auto: the six above, Meteorite for light (55) and Nether Blast for dark (65). Fenrir has
-- none. In S.WEAK_ORDER the six come first, so they win a tie
S.WEAK_ORDER = { 'FIRE', 'ICE', 'WIND', 'EARTH', 'THUNDER', 'WATER', 'LIGHT', 'DARK' }
S.WEAK_PACTS = { LIGHT = { 'METEORITE' }, DARK = { 'NETHER_BLAST' } }
for element, pacts in pairs(S.BURST_PACTS) do
    S.WEAK_PACTS[element] = pacts
end

-- (2026-12-11, Discord thecursedcometh / Jaymz) "Weakness pact": two Rule Set pact names, chosen when the rule fires (as BURST).
-- WEAK_ELEMENT: the magic pact (II, IV from 60) of the element the enemy is weakest to (S.elementScore: the resistance rank of
-- mob_resistances, then the elemental SDT); WEAK_PHYSICAL: the Rage whose damage type (slashing, piercing, blunt) the enemy
-- takes more of (its *_SDT above 0). The avatar that is out first when it is as good, so no switch is paid for nothing. The
-- engine sends these ability ids (no real ability has them).
S.WEAK_ELEMENT    = 'WEAK_ELEMENT'
S.WEAK_PHYSICAL   = 'WEAK_PHYSICAL'
S.WEAK_IDS        = { WEAK_ELEMENT = 65534, WEAK_PHYSICAL = 65533 }
-- the physical Rages by damage type (their pet scripts: xi.damageType; Burning Strike / Flaming Crush are half blunt, half fire)
S.PHYS_TYPE_ORDER = { 'PIERCE', 'SLASH', 'BLUNT' }
S.PHYS_SDT_MOD    = { PIERCE = 'PIERCE_SDT', SLASH = 'SLASH_SDT', BLUNT = 'IMPACT_SDT' }
S.PHYS_TYPE       =
{
    POISON_NAILS = 'PIERCE', CLAW = 'PIERCE', CRESCENT_FANG = 'PIERCE',
    ROCK_THROW = 'SLASH', MEGALITH_THROW = 'SLASH', BARRACUDA_DIVE = 'SLASH', SPINNING_DIVE = 'SLASH', PREDATOR_CLAWS = 'SLASH',
    ECLIPSE_BITE = 'SLASH',
    PUNCH = 'BLUNT', BURNING_STRIKE = 'BLUNT', DOUBLE_PUNCH = 'BLUNT', FLAMING_CRUSH = 'BLUNT', ROCK_BUSTER = 'BLUNT',
    MOUNTAIN_BUSTER = 'BLUNT', TAIL_WHIP = 'BLUNT', AXE_KICK = 'BLUNT', DOUBLE_SLAP = 'BLUNT', RUSH = 'BLUNT', SHOCK_STRIKE = 'BLUNT',
    CHAOTIC_STRIKE = 'BLUNT', MOONLIT_CHARGE = 'BLUNT', CAMISADO = 'BLUNT',
}

-- (r4) how far from its target the avatar may be when a pact goes off: pet_skills.sql pet_skill_distance (the server
-- adds both hitboxes). Not listed: 3 for a pact on the enemy, 20 for a ward on the party.
S.REACH =
{
    METEORITE = 5, ROCK_THROW = 12, MEGALITH_THROW = 12, SLOWGA = 5, THUNDERSPARK = 5, LUNAR_CRY = 12,
    FIRE_II = 10, FIRE_IV = 10, STONE_II = 10, STONE_IV = 10, WATER_II = 10, WATER_IV = 10, AERO_II = 10, AERO_IV = 10,
    BLIZZARD_II = 10, BLIZZARD_IV = 10, THUNDER_II = 10, THUNDER_IV = 10,
    SEARING_LIGHT = 5, INFERNO = 5, EARTHEN_FURY = 5, TIDAL_WAVE = 5, AERIAL_BLAST = 5, DIAMOND_DUST = 5,
    JUDGMENT_BOLT = 5, HOWLING_MOON = 5,
    CAMISADO = 10, SOMNOLENCE = 5, NIGHTMARE = 5, ULTIMATE_TERROR = 5, NETHER_BLAST = 12, RUINOUS_OMEN = 5,
    LUNAR_ROAR = 5, SLEEPGA = 5, METEOR_STRIKE = 12, GEOCRUSH = 12, GRAND_FALL = 12, WIND_BLADE = 12, HEAVENLY_STRIKE = 12,
    THUNDERSTORM = 12,
}

function S.pactReach(name)
    local entry = S.PACTS[name]
    return S.REACH[name] or ((entry and entry[4] == 'enemy') and 3 or 20)
end

-- (r4) the avatar's states a pact can start from (lua getCurrentAction): 16 = nothing (idle or just summoned),
-- 1 = attacking, 0 = none. Anything else (another pact on its way 13 / 4 / 11, a spell...) = busy.
S.READY_ACTIONS = { [0] = true, [1] = true, [16] = true }
S.REACH_MARGIN  = 1 -- yalms on top of the reach: the server's range also counts both hitboxes

-- (r4) can the avatar take this pact now? false + why while it must wait (busy, or too far from the target): the pact
-- is then not sent, so it neither counts as an attempt nor as "did not go off"
function S.avatarReady(pet, name, aim)
    local okA, action = pcall(function() return pet:getCurrentAction() end)
    if okA and not S.READY_ACTIONS[action] then
        return false, 'busy'
    end

    if aim ~= nil and aim:getID() ~= pet:getID() then
        local okD, dist = pcall(function() return pet:checkDistance(aim) end)
        -- (2026-11-30, DEV log: "Claw waits: the avatar is too far (4.9 yalms)" for 30 s while Garuda stood in melee range of
        -- a Goblin) checkDistance is centre to centre, the server's range counts both hitboxes on top of the pact's
        -- distance: so does this check (the old flat margin of 1 when a size cannot be read)
        local okS, sizes = pcall(function() return (pet:getHitboxSize() or 0) + (aim:getHitboxSize() or 0) end)
        local slack = (okS and type(sizes) == 'number' and sizes > 0) and sizes or S.REACH_MARGIN
        if okD and dist ~= nil and dist > S.pactReach(name) + slack then
            return false, string.format('too far (%.1f yalms)', dist)
        end
    end

    return true
end

-- the job's built-in wards (used when the mate has NO Ward rules), in their old order and kinds: healall (2+ under 60%
-- or one under 40%), heal1 (one member under 50%), debuff (the target lacks it), buff (you lack it), timed (every
-- `every` seconds in a fight). idle = also out of combat (with "support out of combat" on).
S.WARDS =
{
    CARBUNCLE = { { 'HEALING_RUBY_II', 'healall' }, { 'HEALING_RUBY', 'heal1' }, { 'SHINING_RUBY', 'buff', idle = true },
                  { 'GLITTERING_RUBY', 'timed', every = 300 } },
    IFRIT     = { { 'CRIMSON_HOWL', 'buff' } },
    TITAN     = { { 'EARTHEN_WARD', 'buff' } },
    LEVIATHAN = { { 'SPRING_WATER', 'healall' }, { 'SLOWGA', 'debuff' } },
    GARUDA    = { { 'WHISPERING_WIND', 'healall' }, { 'HASTEGA', 'buff', idle = true }, { 'AERIAL_ARMOR', 'buff' } },
    SHIVA     = { { 'FROST_ARMOR', 'buff' } },
    RAMUH     = { { 'ROLLING_THUNDER', 'buff' }, { 'LIGHTNING_ARMOR', 'buff' } },
    FENRIR    = { { 'LUNAR_CRY', 'debuff' }, { 'ECLIPTIC_HOWL', 'buff' }, { 'ECLIPTIC_GROWL', 'timed', every = 300 } },
    DIABOLOS  = { { 'NOCTOSHIELD', 'buff' }, { 'DREAM_SHROUD', 'buff' } },
}

-- rule fields: wire names, stored as their position - 1
S.TARGETS = { 'SELF', 'MASTER', 'PARTY', 'ENEMY' }
S.CONDS   = { 'ALWAYS', 'NOT_STATUS', 'STATUS', 'HPP_LT', 'HPP_GTE', 'MY_MPP_GTE', 'MY_MPP_LT' }
S.WHENS   = { 'COMBAT', 'IDLE', 'ANY' }
S.MODES   = { 'AUTO', 'OFF', 'RULES' }            -- Rage / Ward mode 0..2
S.BETWEEN = { 'KEEP', 'RELEASE', 'RELEASE_LOW_MP' } -- 0..2

S.state = S.state or {} -- per mate entity id: { intent, sent, attempts } (lost on a reload: harmless)

-- ---------------------------------------------------------------- small helpers
local function petIdOf(name)
    return name and xi.petId and xi.petId[name] or nil
end

local function abilityId(name)
    return name and xi.jobAbility and xi.jobAbility[name] or nil
end

local function effectId(name)
    return name and xi.effect and xi.effect[name] or nil
end

local function pretty(name)
    local text = tostring(name or '?')
    text = text:sub(1, 1) .. text:sub(2):lower()
    return (text:gsub('_(%a)', function(c) return ' ' .. c:upper() end))
end
S.pretty = pretty

local function nowSecs()
    return GetSystemTime and GetSystemTime() or os.time()
end

local function stateOf(mob)
    local id = mob:getID()
    local st = S.state[id]
    if st == nil then
        st = {}
        S.state[id] = st
    end

    return st
end

function S.nameOfPet(petId)
    for _, name in ipairs(S.ORDER) do
        if petIdOf(name) == petId then
            return name
        end
    end

    return nil
end

function S.indexOf(word)
    word = string.upper(tostring(word or ''))
    for i, name in pairs(S.AVATARS) do
        if name == word then
            return i
        end
    end

    return nil
end

function S.pactIndex(name)
    for i, n in ipairs(S.PACT_LIST) do
        if n == name then
            return i
        end
    end

    return nil
end

local function bits(v, shift, count)
    local n = math.floor(v / 2 ^ shift) % 2 ^ count
    return math.tointeger and math.tointeger(n) or n -- (a whole number on Lua 5.4 too: "70", not "70.0", on the wire)
end

local function positionOf(list, value)
    for i, v in ipairs(list) do
        if v == value then
            return i
        end
    end

    return nil
end

-- ---------------------------------------------------------------- settings (SQUAD_SMN_<mate>)
-- bit 0 stored; bit 1 normal attacks OFF; bits 2-3 Rage mode; bits 4-5 Ward mode; bits 6-7 between pulls; bit 8 support
-- out of combat; bit 9 rules may NOT switch the avatar. 0 (no var) = the defaults, the behaviour before F13.
function S.settingsVar(mateId)
    return 'SQUAD_SMN_' .. tostring(mateId)
end

function S.choiceVar(mateId)
    return 'SQUAD_AVATAR_' .. tostring(mateId)
end

-- the avatar choice that counts now: your order in chat while it holds (SMN_ORDER), else the saved one
function S.choiceOf(mob, master)
    local order = mob:getLocalVar('SMN_ORDER')
    if order ~= 0 and nowSecs() < mob:getLocalVar('SMN_MANUAL_UNTIL') then
        return order
    end

    return master:getCharVar(S.choiceVar(mob:getLocalVar('SQUAD_ID')))
end

function S.ruleVar(mateId, n)
    return string.format('SQUAD_SMNR_%d_%d', tonumber(mateId) or 0, n)
end

function S.packSettings(t)
    local rage, ward, between = tonumber(t.rage) or 0, tonumber(t.ward) or 0, tonumber(t.between) or 0
    for _, v in ipairs({ rage, ward, between }) do
        if v ~= math.floor(v) or v < 0 or v > 2 then
            return nil, 'Rage, Ward and between pulls take 0-2'
        end
    end

    return 1 + (t.engage == false and 2 or 0) + rage * 4 + ward * 16 + between * 64 + (t.idle and 256 or 0)
        + (t.ruleSwitch == false and 512 or 0) + (t.ruleSwitch ~= false and t.switchAll == true and 1024 or 0)
end

function S.unpackSettings(v)
    v = tonumber(v) or 0
    if v <= 0 or v % 2 == 0 then
        return { engage = true, rage = 0, ward = 0, between = 0, idle = false, ruleSwitch = true, switchAll = false, stored = false }
    end

    -- (2026-11-28, Ruri) "Rules may switch" has three steps: off (bit 9), buffs only (the default) and all pacts (bit 10)
    local ruleSwitch = bits(v, 9, 1) == 0
    return { engage = bits(v, 1, 1) == 0, rage = math.min(2, bits(v, 2, 2)), ward = math.min(2, bits(v, 4, 2)),
             between = math.min(2, bits(v, 6, 2)), idle = bits(v, 8, 1) == 1, ruleSwitch = ruleSwitch,
             switchAll = ruleSwitch and bits(v, 10, 1) == 1, stored = true }
end

function S.getSettings(master, mateId)
    return S.unpackSettings(master and master:getCharVar(S.settingsVar(mateId)) or 0)
end

function S.setSettings(master, mateId, t)
    local v, why = S.packSettings(t)
    if v == nil then
        return false, why
    end

    master:setCharVar(S.settingsVar(mateId), v)
    return true
end

-- ---------------------------------------------------------------- pact rules (SQUAD_SMNR_<mate>_<n>)
-- bit 0 on; bits 1-7 the pact (its position in S.PACT_LIST); bits 8-9 target; bits 10-13 condition; bits 14-24 the
-- argument (an effect id, or a percentage); bits 25-26 when; bit 27 protect. 0 = no rule.
function S.encodeRule(r)
    if type(r) ~= 'table' then
        return nil, 'not a rule'
    end

    local pact = S.pactIndex(r.pact or '')
    local target = positionOf(S.TARGETS, r.target)
    local cond = positionOf(S.CONDS, r.cond)
    local when = positionOf(S.WHENS, r.when or 'COMBAT')
    if pact == nil then
        return nil, 'unknown pact ' .. tostring(r.pact)
    elseif target == nil then
        return nil, 'unknown target ' .. tostring(r.target)
    elseif cond == nil then
        return nil, 'unknown condition ' .. tostring(r.cond)
    elseif when == nil then
        return nil, 'unknown time ' .. tostring(r.when)
    end

    local entry = S.PACTS[r.pact]
    if (entry[2] == 'rage' or entry[2] == 'astral' or entry[4] == 'enemy') and r.target ~= 'ENEMY' then
        return nil, 'that pact goes on the enemy: use the target Enemy (a condition on the mate\'s own MP is fine)'
    elseif entry[4] ~= 'enemy' and r.target == 'ENEMY' then
        return nil, 'that pact helps the party: use Itself, You or A party member'
    end

    if entry[2] == 'rage' and r.when ~= nil and r.when ~= 'COMBAT' then
        return nil, 'a Rage pact is for a fight: use In combat'
    end

    local arg = 0
    if r.cond == 'NOT_STATUS' or r.cond == 'STATUS' then
        arg = type(r.arg) == 'number' and r.arg or effectId(r.arg)
        if arg == nil then
            return nil, 'unknown status effect ' .. tostring(r.arg)
        end
    elseif r.cond ~= 'ALWAYS' then
        arg = tonumber(r.arg)
        if arg == nil or arg ~= math.floor(arg) or arg < 0 or arg > 100 then
            return nil, r.cond .. ' needs a percentage 0-100'
        end
    end

    if arg < 0 or arg > 2047 or arg ~= math.floor(arg) then
        return nil, 'the value is out of range'
    end

    return (r.on == false and 0 or 1) + pact * 2 + (target - 1) * 256 + (cond - 1) * 1024 + arg * 16384
        + (when - 1) * 33554432 + (r.protect and 134217728 or 0)
end

local function effectName(id)
    for name, v in pairs(xi.effect or {}) do
        if v == id then
            return name
        end
    end

    return id
end

function S.decodeRule(v)
    v = tonumber(v) or 0
    local pact = v > 0 and S.PACT_LIST[bits(v, 1, 7)] or nil
    if pact == nil then
        return nil
    end

    local cond = S.CONDS[bits(v, 10, 4) + 1] or 'ALWAYS'
    local arg = bits(v, 14, 11)
    return { on = bits(v, 0, 1) == 1, pact = pact, target = S.TARGETS[bits(v, 8, 2) + 1] or 'SELF', cond = cond,
             arg = (cond == 'NOT_STATUS' or cond == 'STATUS') and effectName(arg) or arg, argId = arg,
             when = S.WHENS[bits(v, 25, 2) + 1] or 'COMBAT', protect = bits(v, 27, 1) == 1 }
end

function S.getRules(master, mateId)
    local out = {}
    for n = 1, S.MAX_RULES do
        local r = S.decodeRule(master:getCharVar(S.ruleVar(mateId, n)))
        if r == nil then
            break
        end

        out[#out + 1] = r
    end

    return out
end

local function writeRules(master, mateId, list)
    for n = 1, S.MAX_RULES do
        master:setCharVar(S.ruleVar(mateId, n), list[n] and (S.encodeRule(list[n]) or 0) or 0)
    end
end

-- set rule n (1 .. count + 1). true, or false + why
function S.setRule(master, mateId, n, rule)
    local list = S.getRules(master, mateId)
    if type(n) ~= 'number' or n < 1 or n > #list + 1 or n > S.MAX_RULES then
        return false, string.format('rule number 1-%d', math.min(#list + 1, S.MAX_RULES))
    end

    local v, why = S.encodeRule(rule)
    if v == nil then
        return false, why
    end

    list[n] = S.decodeRule(v)
    writeRules(master, mateId, list)
    return true
end

function S.deleteRule(master, mateId, n)
    local list = S.getRules(master, mateId)
    if list[n] == nil then
        return false, 'no rule ' .. tostring(n)
    end

    table.remove(list, n)
    writeRules(master, mateId, list)
    return true
end

-- settings and the whole rule list at once (a starter): everything is checked first, and only when ALL of it is valid
-- is anything written. true, or false + why (then nothing changed)
function S.replaceAll(master, mateId, settings, rules)
    local sv, why = S.packSettings(settings or {})
    if sv == nil then
        return false, 'settings: ' .. tostring(why)
    end

    if type(rules) ~= 'table' or #rules > S.MAX_RULES then
        return false, string.format('at most %d pact rules', S.MAX_RULES)
    end

    local values = {}
    for i, r in ipairs(rules) do
        local v, whyR = S.encodeRule(r)
        if v == nil then
            return false, string.format('rule %d: %s', i, tostring(whyR))
        end

        values[i] = v
    end

    master:setCharVar(S.settingsVar(mateId), sv)
    for n = 1, S.MAX_RULES do
        master:setCharVar(S.ruleVar(mateId, n), values[n] or 0)
    end

    return true
end

-- move rule n one place up (dir -1) or down (dir 1)
function S.moveRule(master, mateId, n, dir)
    local list = S.getRules(master, mateId)
    local m = n + dir
    if list[n] == nil or list[m] == nil then
        return false, 'cannot move that rule'
    end

    list[n], list[m] = list[m], list[n]
    writeRules(master, mateId, list)
    return true
end

-- ---------------------------------------------------------------- eligibility and costs
-- can this summoner call `name`? has(name) = you have the pact (nil = every avatar its level allows)
function S.allowed(name, level, has)
    if not S.LEVEL[name] or level < S.LEVEL[name] or not petIdOf(name) then
        return false, string.format('%s needs level %d', pretty(name), S.LEVEL[name] or 99)
    end

    -- (a quest of Chains of Promathia gives Diabolos: not on a server without it)
    if name == 'DIABOLOS' and xi.settings and xi.settings.main and xi.settings.main.ENABLE_COP == 0 then
        return false, 'Diabolos needs Chains of Promathia'
    end

    if has ~= nil and name ~= 'CARBUNCLE' and not has(name) then
        return false, string.format('you have no pact with %s yet (win its trial fight)', pretty(name))
    end

    return true
end

-- (2026-12-21) may a mate use this pact as far as merits go? true for a pact without one. The six level 75 pacts need theirs: whose
-- merits count is squad_ability_rules.lua's answer (the owner's for a Classic mate and for a New one with "Merits: yours
-- replace its own", else its own). holder: whose merits, when the caller already knows. False when it cannot be told
function S.merited(name, mob, master, holder)
    local entry = S.PACTS[name]
    if entry == nil or not entry.merit then
        return entry ~= nil
    end

    local ok, count = pcall(function()
        local A = require('modules/custom/lua/squad_ability_rules')
        local info = A.info(abilityId(name))
        local who = holder or A.meritHolder(master, mob)
        if who == nil and mob ~= nil and mob:getObjType() == xi.objType.PC then
            who = mob -- (a bot nobody owns: its own)
        end

        return info and info.merit and A.ownerMerit(who, info.merit) or 0
    end)

    return ok and type(count) == 'number' and count > 0
end

-- the summon spell's MP (a player's cost: spell_list.sql, through GetSpell)
function S.summonCost(name)
    local sid = xi.magic and xi.magic.spell and xi.magic.spell[name]
    if sid and type(GetSpell) == 'function' then
        local ok, cost = pcall(function() return GetSpell(sid):getMPCost() end)
        if ok and type(cost) == 'number' then
            return cost
        end
    end

    return S.SUMMON_MP[name] or 7
end

-- the pact's base MP: the same number canUseBloodPact checks (job_utils/summoner.lua getBaseMPCost)
function S.pactCost(mob, name)
    local id = abilityId(name)
    local f = xi.job_utils and xi.job_utils.summoner and xi.job_utils.summoner.getBaseMPCost
    if id and type(f) == 'function' and type(GetAbility) == 'function' then
        local ok, cost = pcall(function() return f(mob, GetAbility(id)) end)
        if ok and type(cost) == 'number' then
            return cost
        end
    end

    return 9999
end

-- the MP one regen tick costs with `name` out (perpetuation - the mate's reduction - Refresh), for planning only: the
-- map server charges the real amount
function S.netUpkeep(mob, name)
    local f = xi.job_utils and xi.job_utils.summoner and xi.job_utils.summoner.getPerpetuationCost
    local perp = 0
    if type(f) == 'function' and petIdOf(name) then
        local lvl = mob:getMainLvl()
        local ok, v = pcall(f, { getPetID = function() return petIdOf(name) end, getMainLvl = function() return lvl end })
        perp = ok and tonumber(v) or 0
        perp = math.max(1, perp - (mob:getMod(xi.mod.PERPETUATION_REDUCTION) or 0))
    end

    return perp - math.max(0, mob:getMod(xi.mod.REFRESH) or 0)
end

-- the recast of a pact that went off: the ability's recast minus BP Delay (at most 15) and BP Delay II (at most 15),
-- 30 at most in all (char_entity.cpp's rule; a mate has no merits and no Avatar's Favor)
function S.recastOf(mob, id)
    local recast = S.WARD_SECONDS
    if type(GetAbility) == 'function' then
        local ok, v = pcall(function() return GetAbility(id):getRecast() end)
        if ok and type(v) == 'number' and v > 0 then
            recast = v
        end
    end

    local d1 = math.min(15, math.max(0, xi.mod.BP_DELAY and mob:getMod(xi.mod.BP_DELAY) or 0))
    local d2 = math.min(15, math.max(0, xi.mod.BP_DELAY_II and mob:getMod(xi.mod.BP_DELAY_II) or 0))
    return math.max(0, recast - math.min(30, d1 + d2))
end

local function timerVar(kind)
    return kind == 'rage' and 'SQUAD_BP_NEXT' or 'SQUAD_WARD_NEXT'
end

local function resting(mob)
    return xi.animation ~= nil and mob:getAnimation() == xi.animation.HEALING
end

local function petsAllowed(mob)
    local ok, yes = pcall(function() return mob:canUseMisc(xi.zoneMisc.PET) end)
    return not ok or yes ~= false
end

local function currentAvatar(mob)
    local ok, pet = pcall(function() return mob:getPet() end)
    if ok and pet ~= nil and pet:isAlive() then
        return S.nameOfPet(pet:getPetID()), pet
    end

    return nil, nil
end

local function log(mob, text)
    print(string.format('[smn] %s (MP %d/%d): %s', mob:getPacketName(), mob:getMP(), mob:getMaxMP(), text))
end

local function sharedTimer()
    return xi.settings and xi.settings.map and xi.settings.map.BLOOD_PACT_SHARED_TIMER == true
end

-- ---------------------------------------------------------------- summon, release, switch
-- a paid summon of `name` (no avatar out). true, or false + why. The MP is charged only when it worked.
function S.summon(mob, name, now, has, reserve)
    if SquadHasPet(mob) then
        return false, 'an avatar is out'
    end

    local ok, why = S.allowed(name, mob:getMainLvl(), has)
    if not ok then
        return false, why
    elseif resting(mob) then
        return false, 'resting'
    elseif not petsAllowed(mob) then
        return false, 'pets cannot be called here'
    end

    local cost = S.summonCost(name)
    if mob:getMP() < cost + (reserve or 0) then
        return false, string.format('not enough MP to call %s (%d)', pretty(name), cost)
    end

    if not SquadSpawnPet(mob, petIdOf(name)) then
        return false, 'the summon did not work'
    end

    mob:delMP(cost)
    mob:setLocalVar('SMN_LAST_PET', petIdOf(name))
    mob:setLocalVar('SQUAD_PET_PICK', petIdOf(name))
    local _, pet = currentAvatar(mob)
    if pet then
        pcall(function() pet:setMobAbilityEnabled(false) end) -- (no monster TP moves; the map server turns them off too)
        -- (r2 diagnostics, DEV 2026-11-26: pacts did not go off) which step a pact reaches: the avatar's PetSkill call,
        -- then its skill state. Log lines only; nothing else depends on them.
        local who = mob:getPacketName()
        pcall(function()
            pet:addListener('WEAPONSKILL_BEFORE_USE', 'SMN_DIAG_USE', function(p, skillId)
                print(string.format('[smn] %s: the avatar starts skill %s', who, tostring(skillId)))
            end)
            pet:addListener('WEAPONSKILL_STATE_ENTER', 'SMN_DIAG_STATE', function(p, skillId)
                print(string.format('[smn] %s: the avatar is in skill %s', who, tostring(skillId)))
            end)
        end)
    end

    log(mob, string.format('summoned %s for %d MP', pretty(name), cost))
    return true
end

-- release the avatar (no cost, no refund)
function S.release(mob, why)
    local name = currentAvatar(mob)
    if name then
        pcall(function() mob:despawnPet() end)
        log(mob, 'released ' .. pretty(name) .. (why and (' (' .. why .. ')') or ''))
    end

    return name ~= nil
end

-- switch to `name`: nothing when it is already out; eligibility and the cost (+ extra) are checked BEFORE the current
-- one leaves
function S.switchTo(mob, name, now, has, why, extra)
    local current = currentAvatar(mob)
    if current == name then
        return true, 'already out'
    end

    local ok, reason = S.allowed(name, mob:getMainLvl(), has)
    if not ok then
        return false, reason
    elseif resting(mob) then
        return false, 'resting'
    elseif not petsAllowed(mob) then
        return false, 'pets cannot be called here'
    end

    local cost = S.summonCost(name)
    if mob:getMP() < cost + (extra or 0) then
        return false, string.format('not enough MP to call %s and use it', pretty(name))
    end

    if current then
        S.release(mob, why or ('for ' .. pretty(name)))
    end

    mob:setLocalVar('SQUAD_PET_NEXT', 0)
    mob:setLocalVar('SMN_SWAP_NEXT', now + S.SWAP_SECONDS)
    return S.summon(mob, name, now, has, 0)
end

-- ---------------------------------------------------------------- the group's ward reservations (on you)
local function reserveKey(entry, id)
    return effectId(entry.effect) or (1000 + (id or 0))
end

-- (2026-12-21) the same key for a New squadmate's pact (bots_pets.lua), so Classic and New mates see each other's
function S.wardKey(name)
    return reserveKey(S.PACTS[name], abilityId(name))
end

function S.reserved(master, key, mateId, now)
    local by = master:getLocalVar('SMN_RSV_' .. key)
    return by ~= 0 and by ~= mateId and master:getLocalVar('SMN_RSVT_' .. key) > now
end

function S.reserve(master, key, mateId, now, secs)
    if S.reserved(master, key, mateId, now) then
        return false
    end

    master:setLocalVar('SMN_RSV_' .. key, mateId)
    master:setLocalVar('SMN_RSVT_' .. key, now + (secs or S.INTENT_SECONDS))
    return true
end

function S.unreserve(master, key, mateId)
    if master and key and master:getLocalVar('SMN_RSV_' .. key) == mateId then
        master:setLocalVar('SMN_RSV_' .. key, 0)
        master:setLocalVar('SMN_RSVT_' .. key, 0)
    end
end

-- ---------------------------------------------------------------- targets and conditions
local function members(master)
    local out = {}
    local ok, list = pcall(function() return master:getPartyWithTrusts() end)
    for _, m in pairs(ok and list or {}) do
        if m ~= nil and m:isAlive() then
            out[#out + 1] = m
        end
    end

    return out
end

local function hasEffectId(entity, id)
    return id ~= nil and id ~= 0 and entity:hasStatusEffect(id)
end

-- does `who` meet the rule's condition? (MY_MPP_* read the mate itself)
function S.condTrue(rule, who, mob)
    local c, a = rule.cond, tonumber(rule.argId) or 0
    if c == 'ALWAYS' then
        return true
    elseif c == 'NOT_STATUS' then
        return not hasEffectId(who, a)
    elseif c == 'STATUS' then
        return hasEffectId(who, a)
    elseif c == 'HPP_LT' then
        return who:getHPP() < a
    elseif c == 'HPP_GTE' then
        return who:getHPP() >= a
    elseif c == 'MY_MPP_GTE' then
        return mob:getMaxMP() > 0 and mob:getMP() * 100 >= a * mob:getMaxMP()
    elseif c == 'MY_MPP_LT' then
        return mob:getMaxMP() > 0 and mob:getMP() * 100 < a * mob:getMaxMP()
    end

    return false
end

-- the entity a rule acts on now (nil = its condition is not met)
function S.ruleAim(rule, mob, master, target)
    if rule.target == 'ENEMY' then
        if target ~= nil and target:isAlive() and target:isMob() and S.condTrue(rule, target, mob) then
            return target
        end

        return nil
    elseif rule.target == 'SELF' then
        return S.condTrue(rule, mob, mob) and mob or nil
    elseif rule.target == 'MASTER' then
        return master:isAlive() and S.condTrue(rule, master, mob) and master or nil
    end

    -- PARTY: a member near the mate that meets it (the lowest HP one for an HP condition)
    local best = nil
    for _, m in ipairs(members(master)) do
        if mob:checkDistance(m) <= 20 and S.condTrue(rule, m, mob) then
            if best == nil or (rule.cond == 'HPP_LT' and m:getHPP() < best:getHPP()) then
                best = m
            end
        end
    end

    return best
end

-- ---------------------------------------------------------------- dispatch and confirmation
-- ask the avatar for the pact (the player's check first). The recast starts only when it went off (S.onPactDone).
local function dispatch(mob, pet, name, aim, now, key)
    local id = abilityId(name)
    local entry = S.PACTS[name]
    if id == nil or entry == nil or type(GetAbility) ~= 'function' or aim == nil then
        return false, 'unknown pact'
    end

    local check = xi.job_utils and xi.job_utils.summoner and xi.job_utils.summoner.canUseBloodPact
    local okC, code = pcall(function() return type(check) == 'function' and check(mob, pet, aim, GetAbility(id)) or 0 end)
    if not okC or code ~= 0 then
        return false, 'cannot use it now'
    end

    -- (r4) wait for the avatar: not while it is busy, and a pact on the enemy only once the avatar is in its reach (an
    -- avatar too far away makes the pact go off on nobody). A Rage pact sends the avatar in, as a player's does.
    local st0 = stateOf(mob)
    local ready, why = S.avatarReady(pet, name, aim)
    if not ready then
        if entry[4] == 'enemy' and why ~= 'busy' and aim:isMob() and type(SquadPetAttack) == 'function' then
            SquadPetAttack(mob, aim)
        end

        if st0.waitNote ~= name .. why:sub(1, 4) then
            st0.waitNote = name .. why:sub(1, 4)
            log(mob, string.format('%s waits: the avatar is %s', pretty(name), why))
        end

        return false, 'waiting'
    end

    st0.waitNote = nil
    local okA, action = pcall(function() return pet:getCurrentAction() end)
    pet:usePetAbility(id, aim)
    local st = stateOf(mob)
    st.sent = { id = id, name = name, kind = entry[2], at = now, key = key, action = okA and action or '?' }
    if entry[2] ~= 'astral' then
        -- nothing else of this kind while it is on its way; the real recast is set when it went off
        mob:setLocalVar(timerVar(entry[2]), now + S.PENDING_SECONDS)
        if sharedTimer() then
            mob:setLocalVar(timerVar(entry[2] == 'rage' and 'ward' or 'rage'), now + S.PENDING_SECONDS)
        end
    end

    local okN, aimName = pcall(function() return aim:getName() end)
    log(mob, string.format('%s -> %s (avatar action %s)', pretty(name), okN and aimName or '?', tostring(st.sent.action)))
    return true
end

-- from the onUseBloodPact override (the primary target; the MP is charged): the pact went off
function S.onPactDone(summoner, petskillId, now)
    local name = nil
    for n in pairs(S.PACTS) do
        if abilityId(n) == petskillId then
            name = n
        end
    end

    local entry = name and S.PACTS[name]
    if entry == nil then
        return
    end

    now = now or nowSecs()
    if entry[2] == 'astral' then
        summoner:setLocalVar('SMN_AF_USED', 1)
    else
        local recast = S.recastOf(summoner, petskillId)
        summoner:setLocalVar(timerVar(entry[2]), now + recast)
        if sharedTimer() then
            summoner:setLocalVar(timerVar(entry[2] == 'rage' and 'ward' or 'rage'), now + recast)
        end
    end

    local st = S.state[summoner:getID()]
    if st then
        if st.sent and st.sent.id == petskillId then
            S.unreserve(summoner:getMaster(), st.sent.key, summoner:getLocalVar('SQUAD_ID'))
            st.sent = nil
        end

        if st.intent and st.intent.name == name then
            st.intent = nil
        end

        st.attempts = 0
    end

    summoner:setLocalVar('SMN_PACTS', summoner:getLocalVar('SMN_PACTS') + 1)
    summoner:setLocalVar('SMN_RETURN_GRACE', now + S.RETURN_GRACE) -- (Rule Set pacts: restoreChoice waits this moment)
    log(summoner, pretty(name) .. ' went off')
end

-- a dispatched pact that never went off: free its timer for a retry after 5, 10, 15 s (no MP was spent)
local function checkSent(mob, now, master)
    local st = stateOf(mob)
    if st.sent == nil or now < st.sent.at + S.PENDING_SECONDS then
        return
    end

    st.attempts = (st.attempts or 0) + 1
    local wait = math.min(S.RETRY_MAX, S.RETRY_STEP * st.attempts)
    if st.sent.kind ~= 'astral' then
        mob:setLocalVar(timerVar(st.sent.kind), now + wait)
        if sharedTimer() then
            mob:setLocalVar(timerVar(st.sent.kind == 'rage' and 'ward' or 'rage'), now + wait)
        end
    end

    S.unreserve(master, st.sent.key, mob:getLocalVar('SQUAD_ID'))
    log(mob, string.format('%s did not go off; again in %d s', pretty(st.sent.name), wait))
    st.sent = nil
    if st.attempts >= 3 then
        if st.intent then
            S.unreserve(master, st.intent.key, mob:getLocalVar('SQUAD_ID'))
        end

        st.intent = nil
        st.attempts = 0
    end
end

local function cancelIntent(mob, master, why)
    local st = stateOf(mob)
    if st.intent then
        S.unreserve(master, st.intent.key, mob:getLocalVar('SQUAD_ID'))
        log(mob, 'gave up ' .. pretty(st.intent.name) .. (why and (': ' .. why) or ''))
        st.intent = nil
    end
end

-- ---------------------------------------------------------------- built-in wards and Rage (no rules of that kind)
-- the built-in ward to use now, or nil: name, aim, entry
function S.chooseWard(mob, pet, master, target, level, name, now, idle)
    local list = S.WARDS[name or '']
    if not list then
        return nil
    end

    local lowest, low60, low40 = nil, 0, false
    for _, m in ipairs(members(master)) do
        local hpp = m:getHPP()
        if lowest == nil or hpp < lowest:getHPP() then
            lowest = m
        end
        if hpp < 60 then low60 = low60 + 1 end
        if hpp < 40 then low40 = true end
    end

    local fighting = target ~= nil and target:isAlive()
    local mateId = mob:getLocalVar('SQUAD_ID')
    for _, kind in ipairs({ 'healall', 'heal1', 'debuff', 'buff', 'timed' }) do
        for _, w in ipairs(list) do
            local pact = S.PACTS[w[1]]
            if w[2] == kind and pact and level >= pact[3] and abilityId(w[1]) and (not idle or w.idle)
                and mob:getMP() >= S.pactCost(mob, w[1]) then
                if kind == 'healall' and (low60 >= 2 or low40) then
                    return w[1], master, pact
                elseif kind == 'heal1' and lowest ~= nil and lowest:getHPP() < 50 then
                    return w[1], lowest, pact
                elseif kind == 'debuff' and fighting and target:isMob() and not hasEffectId(target, effectId(pact.effect)) then
                    return w[1], target, pact
                elseif kind == 'buff' and (fighting or w.idle) and master:isAlive() and not hasEffectId(master, effectId(pact.effect))
                    and not S.reserved(master, reserveKey(pact, abilityId(w[1])), mateId, now) then
                    return w[1], master, pact
                elseif kind == 'timed' and fighting and now >= mob:getLocalVar('SMN_T_' .. w[1]) then
                    mob:setLocalVar('SMN_T_' .. w[1], now + (w.every or 300))
                    return w[1], master, pact
                end
            end
        end
    end

    return nil
end

-- the strongest Rage this avatar has at this level (the merit pacts only by a rule: they are dear)
function S.bestRage(name, level)
    local best, bestLevel = nil, -1
    for _, n in ipairs(S.PACT_LIST) do
        local p = S.PACTS[n]
        if p[1] == name and p[2] == 'rage' and not p.merit and level >= p[3] and p[3] > bestLevel and abilityId(n) then
            best, bestLevel = n, p[3]
        end
    end

    return best
end

-- the MP kept for the protected rules (the dearest enabled protected pact the mate can use)
function S.protectedReserve(mob, rules)
    local keep, level = 0, mob:getMainLvl()
    for _, r in ipairs(rules) do
        local e = S.PACTS[r.pact]
        if r.on and r.protect and e and level >= e[3] then
            keep = math.max(keep, S.pactCost(mob, r.pact))
        end
    end

    return keep
end

-- ---------------------------------------------------------------- the planner
local function damageWeakness(target, element)
    if target == nil or not (xi.combat and xi.combat.damage and xi.combat.damage.magicalElementSDT and xi.element and xi.element[element or '']) then
        return nil
    end

    local ok, v = pcall(xi.combat.damage.magicalElementSDT, target, xi.element[element])
    return ok and tonumber(v) or nil
end

-- (2026-12-11, Discord thecursedcometh) how weak the target is to an element: higher = weaker, nil = cannot be read; false =
-- it nullifies or absorbs that element. The monster data keeps elemental weakness as a resistance rank (mob_resistances
-- *_res_rank, negative = weak; no family has an elemental SDT above 0), so the rank counts first: score = -rank, plus the
-- elemental damage taken (SDT) as a fraction (+0.5 for +50%). Before, only the SDT was read, and "Auto (weakness)" never saw
-- that crabs are weak to ice and lightning.
function S.elementScore(target, element)
    local tbl = xi.data and xi.data.element and xi.data.element.dataTable
    local id = xi.element and xi.element[element or '']
    local row = tbl and id and tbl[id] or nil
    local sdt = damageWeakness(target, element)
    if target == nil or (row == nil and sdt == nil) then
        return nil
    end

    local function mod(m)
        if m == nil or m == 0 then
            return 0
        end

        local ok, v = pcall(function() return target:getMod(m) end)
        return ok and tonumber(v) or 0
    end

    -- (without the element table: the SDT alone, as before)
    if row ~= nil and (mod(row[7]) > 0 or mod(row[8]) > 0) then
        return false -- (its _NULL or _ABSORB)
    end

    return -(row and mod(row[6]) or 0) + ((sdt or 1) - 1)
end

-- (2026-12-21) the strongest Rage pact of an element's damage at this level (S.WEAK_PACTS), or nil
function S.elementPact(element, level)
    local best = nil
    for _, name in ipairs(S.WEAK_PACTS[element or ''] or {}) do
        if level >= S.PACTS[name][3] and abilityId(name) then
            best = name
        end
    end

    return best
end

-- (2026-12-21) can this avatar hit its own element with a pact at this level? Fenrir never can, Carbuncle from 55
function S.canExploit(name, level)
    local pact = S.elementPact(S.ELEMENT[name or ''], level)
    return pact ~= nil and S.PACTS[pact][1] == name
end

-- the best allowed avatar against the target (nil = nothing stands out: every allowed avatar's element is as good).
-- Ties keep the avatar that is out (current), then S.TIE_ORDER. Returns the avatar and its score.
-- (2026-12-21, the owner's DEV test: against a Goblin, weak to light, Auto called Carbuncle and the Weakness rule Ifrit) only
-- avatars with a pact of their own element count (S.canExploit). fits(name): another test in its place
-- (2026-12-21, the owner's DEV test: a Rabbit, as weak to thunder as to water; Auto called Leviathan, the Weakness rule Ramuh) equal
-- weaknesses go by the order of the Weakness pact's elements (S.WEAK_ORDER); Fenrir, with no pact of his own element, last
S.TIE_ORDER = { 'IFRIT', 'SHIVA', 'GARUDA', 'TITAN', 'RAMUH', 'LEVIATHAN', 'CARBUNCLE', 'DIABOLOS', 'FENRIR' }

function S.bestFor(target, level, has, current, fits)
    local best, bestV, worstV = nil, nil, nil
    for _, name in ipairs(S.TIE_ORDER) do
        local use = S.canExploit(name, level)
        if fits ~= nil then
            use = fits(name)
        end

        if use and S.allowed(name, level, has) then
            local v = S.elementScore(target, S.ELEMENT[name])
            if v ~= nil then
                local score = v == false and -100 or v
                worstV = (worstV == nil or score < worstV) and score or worstV
                if bestV == nil or score > bestV or (score == bestV and name == current) then
                    best, bestV = name, score
                end
            end
        end
    end

    if best == nil or bestV <= worstV or bestV <= 0 then
        return nil, bestV
    end

    return best, bestV
end

-- (2026-12-13) the avatar clearly better against the target than the one that is out (an element at least one resistance rank
-- weaker), or nil: "Auto (weakness)" of a squad mate (plan) and of a bot (bots_pets.lua smnSettle)
function S.betterAvatar(target, level, has, current)
    local best, v = S.bestFor(target, level, has, current)
    local mine = current and S.elementScore(target, S.ELEMENT[current]) or nil
    mine = mine == false and -100 or mine or 0
    if mine > 0 and not S.canExploit(current, level) then
        mine = 0 -- (a weakness it has no pact for)
    end

    if best ~= nil and best ~= current and v >= mine + 1 then
        return best
    end

    return nil
end

-- (2026-12-21) may Auto take this avatar for an Astral Flow that is on? Not Diabolos: Ruinous Omen takes a share of the enemy's
-- HP, next to nothing from a notorious monster. Chosen by the player he uses it
function S.astralFits(name)
    return S.ASTRAL[name] ~= nil and name ~= 'DIABOLOS'
end

-- the avatar for an Astral Flow that is on: `wanted` when it has an Astral Flow pact, else the one the target is weakest to,
-- else the first allowed
function S.astralAvatar(target, level, has, wanted)
    if S.ASTRAL[wanted or ''] ~= nil then
        return wanted
    end

    local best = S.bestFor(target, level, has, nil, S.astralFits)
    for _, name in ipairs(S.ORDER) do
        if best == nil and S.astralFits(name) and S.allowed(name, level, has) then
            best = name
        end
    end

    return best
end

-- the avatars a rule may take: a squad mate's are its owner's (master); a bot passes its own (master nil)
local function avatarsOf(master, has)
    if master == nil then
        return has
    end

    local ok, owned = pcall(function() return xi.squad.avatarHas(master) end)
    return ok and owned or nil
end

-- a monster that sleeps: any damage wakes it
function S.asleep(mob)
    local ok, is = pcall(function()
        return
            mob:isAlive() and
            (mob:hasStatusEffect(xi.effect.SLEEP_I) or
            mob:hasStatusEffect(xi.effect.SLEEP_II) or
            mob:hasStatusEffect(xi.effect.LULLABY))
    end)

    return ok and is == true
end

-- (2026-12-21: light and dark too, S.WEAK_PACTS)
-- (2026-12-11) WEAK_ELEMENT: the magic pact of the element the target is weakest to, or nil (no magic pact yet, below level
-- 10; nothing usable). Nothing stands out (all elements alike): the magic pact of the avatar that is out, if it has one.
-- fixed (2026-12-21): the avatar its player chose for it, or nil (Auto, Keep, None): it wins a tie, also over the one that is out
function S.weakElementPact(mob, master, aim, has, fixed)
    if aim == nil then
        return nil
    end

    local level = mob:getMainLvl()
    has = avatarsOf(master, has)
    local current = currentAvatar(mob)
    local best, bestV, minV, currentPact, fixedPact, fixedV = nil, nil, nil, nil, nil, nil
    for _, element in ipairs(S.WEAK_ORDER) do
        local name = S.elementPact(element, level)
        local entry = name and S.PACTS[name]
        local v = S.elementScore(aim, element)
        if v ~= false and entry and S.allowed(entry[1], level, has) then
            v = v or 0
            minV = (minV == nil or v < minV) and v or minV
            if entry[1] == current then
                currentPact = name
            end

            if entry[1] == fixed then
                fixedPact, fixedV = name, v
            end

            -- the weakest element; a tie keeps the avatar that is out, then S.WEAK_ORDER
            if bestV == nil or v > bestV or (v == bestV and entry[1] == current) then
                best, bestV = name, v
            end
        end
    end

    if fixedPact ~= nil and fixedV >= bestV then
        return fixedPact
    end

    if best ~= nil and bestV <= minV and currentPact then
        return currentPact -- (nothing stands out: the avatar that is out, no switch)
    end

    return best
end

-- (2026-12-11) WEAK_PHYSICAL: the Rage of the damage type the target takes the most extra damage from (its *_SDT above 0),
-- or nil (no physical weakness, or no Rage of that type the mate can use). Within the type: the avatar that is out first,
-- then the strongest Rage (the highest level).
function S.physSdt(target, kind)
    local m = xi.mod and xi.mod[S.PHYS_SDT_MOD[kind] or '']
    if target == nil or m == nil then
        return 0
    end

    local ok, v = pcall(function() return target:getMod(m) end)
    return ok and tonumber(v) or 0
end

function S.weakPhysicalPact(mob, master, aim, has)
    if aim == nil then
        return nil
    end

    local level = mob:getMainLvl()
    has = avatarsOf(master, has)
    local current = currentAvatar(mob)
    local best, bestScore = nil, nil
    for t, kind in ipairs(S.PHYS_TYPE_ORDER) do
        local sdt = S.physSdt(aim, kind)
        if sdt > 0 then
            for _, name in ipairs(S.PACT_LIST) do
                local entry = S.PACTS[name]
                if S.PHYS_TYPE[name] == kind and level >= entry[3] and S.allowed(entry[1], level, has) and abilityId(name) then
                    -- the type first (its SDT), then the avatar that is out, then the Rage's level, then the type order
                    local score = sdt * 1000 + (entry[1] == current and 500 or 0) + entry[3] - t * 0.01
                    if bestScore == nil or score > bestScore then
                        best, bestScore = name, score
                    end
                end
            end
        end
    end

    return best
end

local function manualHold(mob, now)
    return now < mob:getLocalVar('SMN_MANUAL_UNTIL')
end

-- the pet id squadPetId summons for "your choice" (kept for squad.lua; nil = its own pick)
function S.pickId(mob, master, level, has)
    if master == nil then
        return nil
    end

    local name = S.AVATARS[S.choiceOf(mob, master)]
    if name and S.allowed(name, level, has) then
        return petIdOf(name)
    end

    return nil
end

-- the avatar this mate should have when nothing special is going on: your choice, Keep (the last one), or the default
-- (B8, 2026-11-27) tell you once why a fixed avatar cannot be called (the level, a missing pact); said again only when
-- the reason changes. Cleared once the avatar can be called.
function S.noteChoice(mob, master, name, why)
    local st = stateOf(mob)
    local note = name and why and (name .. ':' .. why) or nil
    if note == st.choiceNote then
        return
    end

    st.choiceNote = note
    if note ~= nil then
        log(mob, string.format('your choice %s cannot be called: %s', pretty(name), why))
        pcall(function()
            master:printToPlayer(string.format('%s cannot call %s: %s. No other avatar is called in its place; pick another in '
                .. 'Gambits (Summoner) or with !squad avatar.', mob:getPacketName(), pretty(name), why))
        end)
    end
end

local function wantedAvatar(mob, master, level, has, defaultPick)
    local choice = S.choiceOf(mob, master)
    local name = S.AVATARS[choice]
    if name then
        -- (B8) a fixed choice is used, or nothing: before, an avatar it could not call fell through to the random default
        -- pick (Garuda one time in seven) without a word
        local ok, why = S.allowed(name, level, has)
        S.noteChoice(mob, master, name, not ok and why or nil)
        return ok and name or nil
    end

    if choice == S.KEEP then
        local last = S.nameOfPet(mob:getLocalVar('SMN_LAST_PET'))
        if last and S.allowed(last, level, has) then
            return last
        end

        -- nothing out yet: the avatar of the first enabled pact rule the mate can use now (its level, the pact's level,
        -- and the avatar's own level and pact: S.allowed), so "Keep current" starts with the rules' avatar
        local mateId = mob:getLocalVar('SQUAD_ID')
        for _, r in ipairs(S.getRules(master, mateId)) do
            local e = S.PACTS[r.pact]
            if r.on and e and level >= e[3] and abilityId(r.pact) and S.allowed(e[1], level, has) then
                return e[1]
            end
        end
    end

    local okP, picked = pcall(function() return defaultPick and defaultPick(mob) end)
    return (okP and picked and S.nameOfPet(picked)) or 'CARBUNCLE'
end

-- an intent from the rules (in order), or nil
local function chooseRule(mob, master, target, rules, settings, level, has, now, fighting)
    local mateId = mob:getLocalVar('SQUAD_ID')
    local current = currentAvatar(mob)
    -- (2026-11-28, Discord "Summoner Gambits", Ruri: Garuda came first and stayed although Shiva was chosen; the owner) with a fixed choice only a buff (a ward) may use another avatar: at the start of a fight a
    -- missing buff calls that avatar first, and the fixed one comes as soon as the buff is done (no extra Shiva summon in
    -- between); a Rage or Astral Flow pact of another avatar is not used (the fixed avatar fights with its own)
    local fixed = S.AVATARS[S.choiceOf(mob, master)]
    -- (2026-11-28, Ruri) "Rules may switch: all pacts" lifts that once the fixed avatar is out: any pact rule may borrow its
    -- avatar, which goes back to the fixed one as soon as the pact is done (SMN_BORROWED), as a buff does. With no avatar out
    -- it is the same as Buffs only, so the fixed avatar still comes first (a missing buff's avatar before it)
    local fixedOk = fixed ~= nil and S.allowed(fixed, level, has) and not (settings.switchAll and current ~= nil)
    for i, r in ipairs(rules) do
        local entry = S.PACTS[r.pact]
        if fixedOk and entry and entry[1] ~= fixed and entry[2] ~= 'ward' then
            entry = nil
        end
        -- (All pacts) a Rage pact of another avatar borrows it only when its timer is ready now: an intent waiting for the timer
        -- would keep the borrowed avatar out, and the fixed one would never come back
        if entry and fixed ~= nil and settings.switchAll and entry[1] ~= fixed and entry[2] == 'rage'
            and mob:getLocalVar(timerVar('rage')) > now then
            entry = nil
        end
        local whenOk = (fighting and (r.when == 'COMBAT' or r.when == 'ANY'))
            or (not fighting and settings.idle and (r.when == 'IDLE' or r.when == 'ANY'))
        local kindOff = entry and ((entry[2] == 'rage' and settings.rage == 1) or (entry[2] == 'ward' and settings.ward == 1))
        if r.on and entry and whenOk and not kindOff and level >= entry[3] and abilityId(r.pact) and S.merited(r.pact, mob, master)
            and (entry[2] ~= 'astral' or mob:hasStatusEffect(xi.effect.ASTRAL_FLOW))
            and (entry[2] ~= 'rage' or fighting) and S.allowed(entry[1], level, has) then
            local needSwitch = current ~= entry[1]
            local switchOk = not needSwitch or (settings.ruleSwitch and not manualHold(mob, now)
                and now >= mob:getLocalVar('SMN_SWAP_NEXT') and petsAllowed(mob))
            local aim = switchOk and S.ruleAim(r, mob, master, target) or nil
            local key = entry[4] ~= 'enemy' and reserveKey(entry, abilityId(r.pact)) or nil
            if aim and (key == nil or S.reserve(master, key, mateId, now, S.INTENT_SECONDS)) then
                return { rule = i, name = r.pact, avatar = entry[1], kind = entry[2], key = key, expires = now + S.INTENT_SECONDS }
            end
        end
    end

    return nil
end

-- (2026-11-30, the owner: Blood Pacts as ordinary Rule Set rules) the engine asks for a pact of a Rule Set rule
-- (G_REACTION::PACT, squad_pact_rule.h): the avatar is to use pact abilityId on aim. Taken on as this mate's intent (the
-- same path as a Summoner-section rule: switch, MP, timer, retries). true = taken on (or already on its way); false =
-- not now (another pact on its way, the pact not usable now, its timer far off, the avatar cannot be had), so the
-- engine tries the rule's next action / the next rule. A rule earlier in the set replaces an intent of a later one that
-- has not been sent yet.
S.ENGINE_TIMER_SLACK = 2 -- seconds: a pact whose timer is ready this soon is taken on (the avatar may need a switch first)
S.RETURN_GRACE       = 3 -- seconds after a borrowed avatar's pact before it goes home (the set's next rule may want it)

-- (2026-11-30) the magic pact for the skillchain window open on aim now, or nil (no window, or no element of it the mate can
-- use: level, avatar level, a pact with that avatar). The avatar that is out comes first; then the highest burst tier.
function S.burstPact(mob, master, aim, has)
    local burst = xi.combat and xi.combat.magicBurst and xi.combat.magicBurst.getMagicBurstTier
    if type(burst) ~= 'function' or xi.element == nil or aim == nil then
        return nil
    end

    local level = mob:getMainLvl()
    has = avatarsOf(master, has)
    local current = currentAvatar(mob)
    local best, bestScore = nil, -1
    for i, element in ipairs(S.BURST_ORDER) do
        local okT, tier = pcall(burst, aim, xi.element[element])
        if okT and type(tier) == 'number' and tier > 0 then
            local pair = S.BURST_PACTS[element]
            local name = level >= S.PACTS[pair[2]][3] and pair[2] or pair[1]
            local entry = S.PACTS[name]
            if level >= entry[3] and S.allowed(entry[1], level, has) and abilityId(name) then
                -- (the avatar that is out first, then the higher tier, then the order above)
                local score = (entry[1] == current and 1000 or 0) + tier * 10 + (#S.BURST_ORDER - i)
                if score > bestScore then
                    best, bestScore = name, score
                end
            end
        end
    end

    return best
end

-- the pact a Rule Set rule means now, or nil: the engine's ability id, or one chosen when the rule fires (Burst pact 0, the
-- Weakness pacts S.WEAK_IDS). Also for a bot or a mate's body (gambits_member.lua: master nil, has = its own avatars).
-- fixed: the avatar its player chose for it (S.weakElementPact)
function S.rulePact(mob, master, aim, abilityIdIn, has, fixed)
    if abilityIdIn == 0 then
        return S.burstPact(mob, master, aim, has) -- (2026-11-30) "Burst pact": the window's element decides
    elseif abilityIdIn == S.WEAK_IDS.WEAK_ELEMENT then
        return S.weakElementPact(mob, master, aim, has, fixed) -- (2026-12-11) "Weakness pact (element)"
    elseif abilityIdIn == S.WEAK_IDS.WEAK_PHYSICAL then
        return S.weakPhysicalPact(mob, master, aim, has) -- (2026-12-11) "Weakness pact (physical)"
    end

    for name in pairs(S.PACTS) do
        if abilityId(name) == abilityIdIn then
            return name
        end
    end

    return nil
end

function S.requestFromEngine(mob, aim, abilityIdIn, ruleIndex)    local master = mob:getMaster()
    if master == nil or aim == nil or not aim:isAlive() or resting(mob) then
        return false
    end

    local name = S.rulePact(mob, master, aim, abilityIdIn, nil, S.AVATARS[S.choiceOf(mob, master)])

    local entry = name and S.PACTS[name]
    if entry == nil then
        return false
    end

    local now = nowSecs()
    local st = stateOf(mob)
    local current = st.intent
    if current ~= nil and current.engine and current.name == name and current.aimId == aim:getID() then
        -- (the same request again: still wanted. Its 30 s are NOT renewed: a pact that cannot go off in that time is
        -- dropped, so a borrowed avatar does not stay out for a whole fight - DEV test 2026-11-30)
        return true
    end

    if st.gaveUp ~= nil and st.gaveUp.name == name and now < st.gaveUp.untilAt then
        return false -- (dropped a moment ago after 30 s: not asked for again at once, so the avatar can go home)
    end

    if st.sent ~= nil then
        return false -- (a pact on its way: one at a time)
    end

    if current ~= nil and not (current.engine and (current.ruleIndex or 0) > ruleIndex) then
        return false -- (busy with an earlier rule's pact, or a Summoner-section rule / order)
    end

    local level = mob:getMainLvl()
    local fighting = mob:isEngaged() or master:isEngaged()
    local okH, has = pcall(function() return xi.squad.avatarHas(master) end) -- (the avatars you have a pact with, as petTick)
    has = okH and has or nil
    if level < entry[3] or not S.merited(name, mob, master) or not S.allowed(entry[1], level, has) or mob:getLocalVar('SMN_RELEASED_UNTIL') > now
        or (entry[2] == 'rage' and not fighting)
        or (entry[2] == 'astral' and not (xi.effect and mob:hasStatusEffect(xi.effect.ASTRAL_FLOW))) then
        return false
    end

    if entry[2] ~= 'astral' and mob:getLocalVar(timerVar(entry[2])) > now + S.ENGINE_TIMER_SLACK then
        return false -- (its Blood Pact timer is not ready: the rule tries again later)
    end

    -- (2026-11-30, the owner: "a default avatar is reasonable, the rest should be controlled by Gambits") the pact rule is the
    -- permission: it may borrow the avatar it needs, Rage too; the Summoner section's Rage / Ward mode and "Rules may switch"
    -- are for its own rules only. The chosen avatar is the default: the mate goes back to it after a borrowed pact
    -- (restoreChoice). The brakes: none while your own order ("Lina Garuda", "release") holds, none where pets are not allowed.
    -- No switch hold: the Blood Pact timers (above) and one pact at a time say how often.
    local mateId = mob:getLocalVar('SQUAD_ID')
    local currentPet = currentAvatar(mob)
    if currentPet ~= entry[1] and (manualHold(mob, now) or not petsAllowed(mob)) then
        return false
    end

    -- a party buff is reserved on you while one Summoner is on its way to it (several SMN mates)
    local key = entry[4] ~= 'enemy' and reserveKey(entry, abilityId(name)) or nil
    if key ~= nil and not S.reserve(master, key, mateId, now, S.INTENT_SECONDS) then
        return false
    end

    if current ~= nil then
        cancelIntent(mob, master, 'an earlier rule comes first')
    end

    st.intent = { engine = true, ruleIndex = ruleIndex, aimId = aim:getID(), aim = aim, name = name, avatar = entry[1],
                  kind = entry[2], key = key, expires = now + S.INTENT_SECONDS }
    log(mob, string.format('Rule Set rule %d: %s', ruleIndex, pretty(name)))
    return true
end

-- move the intent on: switch if needed (only when it can pay summon + pact + the upkeep while it waits), then the pact
local function progressIntent(mob, master, target, rules, has, now)
    local st = stateOf(mob)
    local intent = st.intent
    if intent == nil then
        return false
    end

    if now > intent.expires then
        if intent.engine then
            st.gaveUp = { name = intent.name, untilAt = now + S.INTENT_SECONDS } -- (not asked for again at once)
        end
        cancelIntent(mob, master, 'took too long')
        return false
    end

    local aim = nil
    if intent.engine then
        -- (2026-11-30) a Rule Set rule's pact: its aim, as long as it is still there (the engine checked the conditions)
        local okA, alive = pcall(function() return intent.aim ~= nil and intent.aim:isAlive() end)
        aim = (okA and alive) and intent.aim or nil
    else
        local r = rules[intent.rule]
        aim = (r and r.pact == intent.name) and S.ruleAim(r, mob, master, target) or nil
    end
    if aim == nil then
        cancelIntent(mob, master, 'no longer needed')
        return false
    end

    local current, pet = currentAvatar(mob)
    local cost = S.pactCost(mob, intent.name)
    local readyAt = intent.kind == 'astral' and now or mob:getLocalVar(timerVar(intent.kind))
    if current ~= intent.avatar then
        local wait = math.max(0, readyAt - now)
        local upkeep = math.max(0, S.netUpkeep(mob, intent.avatar)) * math.ceil(wait / S.TICK_SECONDS)
        local ok, why = S.switchTo(mob, intent.avatar, now, has, 'for ' .. pretty(intent.name), cost + upkeep)
        if not ok then
            cancelIntent(mob, master, why)
            return false
        end

        -- (2026-11-28) borrowed from a fixed choice for this buff: it goes back as soon as the buff is done (restoreChoice)
        local choiceNow = S.choiceOf(mob, master)
        local fixedNow = S.AVATARS[choiceNow]
        -- (2026-12-11, the owner's DEV test: Hastega borrowed Garuda from Leviathan, and Garuda stayed the whole fight) under
        -- Auto (weakness) the avatar is borrowed too: once the pact is done, Auto looks at the enemy again (plan)
        mob:setLocalVar('SMN_BORROWED', ((fixedNow ~= nil and fixedNow ~= intent.avatar) or choiceNow == 0) and 1 or 0)
        if choiceNow == 0 then
            mob:setLocalVar('SMN_LAST_TGT', 0)
        end

        current, pet = currentAvatar(mob)
    end

    if pet == nil or st.sent ~= nil or now < readyAt or mob:getMP() < cost then
        return true -- (waiting: the timer, the MP, or the pact on its way; the intent expires if it never comes)
    end

    dispatch(mob, pet, intent.name, aim, now, intent.key)
    return true
end

-- (B8, 2026-11-27) a fixed avatar choice comes back after a pact rule switched away from it: with no pact on its way, the
-- switch hold over (SMN_SWAP_NEXT), no manual order holding the current one, the summon + 2 ticks of upkeep affordable,
-- and no enabled rule for the avatar that is out able to act now (so a Claw rule that still fits keeps Garuda instead
-- of switching back and forth). true when it switched.
function S.restoreChoice(mob, master, rules, settings, level, has, now, fighting, target)
    local mateId = mob:getLocalVar('SQUAD_ID')
    local fixed = S.AVATARS[S.choiceOf(mob, master)]
    local current = currentAvatar(mob)
    -- (2026-11-28) borrowed for a buff (SMN_BORROWED): back as soon as that is done, without the switch hold
    local borrowed = mob:getLocalVar('SMN_BORROWED') == 1
    if fixed == nil or current == nil or current == fixed or manualHold(mob, now)
        or (not borrowed and now < mob:getLocalVar('SMN_SWAP_NEXT')) then
        return false
    end

    if not S.allowed(fixed, level, has) then
        return false -- (wantedAvatar says why once)
    end

    -- (2026-11-30) Rule Set pacts: a moment after a borrowed avatar's pact went off, the set's next rule may still want that
    -- avatar (Hastega, then Claw while Garuda is out); it goes home only when no rule asked for it in that moment
    if borrowed and mob:getLocalVar('SQUAD_PACT_RULES') > 0 and now < mob:getLocalVar('SMN_RETURN_GRACE') then
        return false
    end

    for _, r in ipairs(rules) do
        local e = S.PACTS[r.pact]
        local whenOk = (fighting and (r.when == 'COMBAT' or r.when == 'ANY'))
            or (not fighting and settings.idle and (r.when == 'IDLE' or r.when == 'ANY'))
        local kindOff = e and ((e[2] == 'rage' and settings.rage == 1) or (e[2] == 'ward' and settings.ward == 1))
        -- (2026-11-28) only another buff of the borrowed avatar keeps it (its Rage pacts are not used with a fixed choice)
        if r.on and e and e[1] == current and e[2] == 'ward' and whenOk and not kindOff and level >= e[3]
            and S.ruleAim(r, mob, master, target) ~= nil then
            return false -- (another buff of the avatar that is out still fits: it stays for it)
        end
    end

    local ok = S.switchTo(mob, fixed, now, has, 'back to your choice', 2 * math.max(0, S.netUpkeep(mob, fixed)))
    if ok == true then
        mob:setLocalVar('SMN_BORROWED', 0)
        mob:setLocalVar('SMN_SWAP_NEXT', now + S.FIXED_HOLD) -- (the next buff may borrow again soon)
    end

    return ok == true
end

-- (Gambits-only plan: pets wholly in Gambits) the mate's Rule Set holds pet commands: they call the avatar, send it at the
-- enemy and release it (S.ruleCall, squad_pet_rule.lua), so the settings below do none of that by themselves. An avatar a
-- Blood Pact needs is still called for it: that is carrying the pact out.
local function petByRules(mob)
    return mob:getLocalVar('SQUAD_PET_RULES') > 0
end

-- the pet command "Call" of a squad Summoner: the avatar of its Summoner settings (Auto: the one the enemy is weakest to),
-- paid with MP like every summon; a fallen avatar comes back after the usual wait. True when one was called.
-- (owner, 2026-12-07) which: the avatar the rule names ("Call: Garuda"), when the squad has it at this level; the rule's own
-- wait says how soon a fallen avatar comes back (no wait of the squad's here)
function S.ruleCall(mob, master, target, now, has, which)
    if master == nil or resting(mob) or currentAvatar(mob) or mob:getLocalVar('SMN_RELEASED_UNTIL') > now then
        return false
    end

    local level, mateId = mob:getMainLvl(), mob:getLocalVar('SQUAD_ID')
    if which ~= nil then
        if not S.allowed(which, level, has) then
            return false
        end

        return S.summon(mob, which, now, has, 2 * math.max(0, S.netUpkeep(mob, which))) == true
    end

    local name = wantedAvatar(mob, master, level, has, nil)
    if target ~= nil and S.choiceOf(mob, master) == 0 and not manualHold(mob, now) then
        local best = S.bestFor(target, level, has)
        if best then
            name = best
            mob:setLocalVar('SMN_LAST_TGT', target:getID())
        end
    end

    local ok = name ~= nil and S.summon(mob, name, now, has, 2 * math.max(0, S.netUpkeep(mob, name)))
    return ok == true
end

-- one planning step; fighting = a combat tick with a living target
local function plan(mob, master, target, now, has, defaultPick, fighting)
    local st = stateOf(mob)
    local level = mob:getMainLvl()
    local mateId = mob:getLocalVar('SQUAD_ID')
    local settings = S.getSettings(master, mateId)
    local rules = S.getRules(master, mateId)
    -- (2026-11-30, the owner) the mate's live Rule Set has Blood Pact rules (squad.lua counts them in SQUAD_PACT_RULES): they
    -- decide the pacts (S.requestFromEngine). The Summoner section's pact rules and the built-in Rage / Ward choice are not
    -- used; its settings (avatar, normal attacks, between pulls) still are.
    local fromSet = mob:getLocalVar('SQUAD_PACT_RULES') > 0
    if fromSet then
        rules = {}
    end

    if resting(mob) then
        S.onRest(mob, 'sitting')
        return
    end

    checkSent(mob, now, master)

    if mob:getLocalVar('SMN_RELEASED_UNTIL') > now then
        return -- (you released it: no avatar until the time is up)
    end

    -- Astral Flow, once it is on (asked for in party chat: "2hr" or its name, or a Gambits rule): the Astral Flow pact of the
    -- avatar that is out, or of one called for it (your choice, else the enemy's weakness). It comes before every other pact;
    -- needs level x 2 MP and the summon's, as for a player.
    -- (2026-12-02, Discord Seinto / the owner) no longer by itself on a notorious monster under 70%: it fired on Promyvion's
    -- Memory Receptacles (flagged notorious) and other easy NMs, and no other job uses its 2-hour ability by itself.
    local afId = xi.effect and xi.effect.ASTRAL_FLOW
    if afId == nil or not mob:hasStatusEffect(afId) then
        mob:setLocalVar('SMN_AF_USED', 0)
    elseif fighting and mob:getLocalVar('SMN_AF_USED') == 0 and st.sent == nil and (st.intent == nil or st.intent.kind ~= 'astral') then
        local name = currentAvatar(mob)
        local cost = 0
        if S.ASTRAL[name or ''] == nil then
            name = wantedAvatar(mob, master, level, has, defaultPick)
            if S.AVATARS[S.choiceOf(mob, master)] == nil then
                name = S.bestFor(target, level, has, nil, S.astralFits) or name
            end

            name = S.astralAvatar(target, level, has, name)
            cost = name ~= nil and S.summonCost(name) or 0
        end

        if name ~= nil and mob:getMP() >= cost + S.pactCost(mob, S.ASTRAL[name]) then
            cancelIntent(mob, master, 'Astral Flow comes first')
            st.intent = { engine = true, ruleIndex = 0, aimId = target:getID(), aim = target, name = S.ASTRAL[name], avatar = name,
                          kind = 'astral', expires = now + S.INTENT_SECONDS }
            log(mob, string.format('Astral Flow: %s', pretty(S.ASTRAL[name])))
        end
    end

    if st.intent == nil and st.sent == nil then
        st.intent = chooseRule(mob, master, target, rules, settings, level, has, now, fighting)
        if st.intent then
            log(mob, string.format('rule %d: %s', st.intent.rule, pretty(st.intent.name)))
        end
    end

    local busy = progressIntent(mob, master, target, rules, has, now)
    local current, pet = currentAvatar(mob)

    -- an avatar for the fight when it has none: a paid summon that keeps 2 ticks of upkeep in hand
    -- (2026-11-30) not with the default avatar None: an avatar comes only for a pact
    local noneChoice = S.choiceOf(mob, master) == S.NONE
    local byRules = petByRules(mob)
    if fighting and pet == nil and st.intent == nil and not noneChoice and not byRules and now >= mob:getLocalVar('SQUAD_PET_NEXT') then
        local name = wantedAvatar(mob, master, level, has, defaultPick)
        -- (B8) Auto: the first summon of a fight is already the avatar the enemy is weakest to (before, the random
        -- default pick came first and the weakness switch paid a second summon a moment later)
        if S.choiceOf(mob, master) == 0 and not manualHold(mob, now) then
            local best = S.bestFor(target, level, has)
            if best then
                name = best
                mob:setLocalVar('SMN_LAST_TGT', target:getID())
            end
        end

        local ok = name ~= nil and S.summon(mob, name, now, has, 2 * math.max(0, S.netUpkeep(mob, name)))
        mob:setLocalVar('SQUAD_PET_NEXT', now + (ok and 120 or 10))
        if ok and S.AVATARS[S.choiceOf(mob, master)] == name then
            -- (2026-11-28) the fixed choice came out first: a buff for another avatar waits FIXED_HOLD seconds
            mob:setLocalVar('SMN_SWAP_NEXT', now + S.FIXED_HOLD)
            mob:setLocalVar('SMN_BORROWED', 0)
        end
        current, pet = currentAvatar(mob)
    end

    if pet == nil then
        return
    end

    -- normal attacks: on unless you turned them off; never stopped by Rage, its timer, MP or a reserve
    if fighting and settings.engage and not byRules then
        SquadPetAttack(mob, target)
    end

    if busy or st.intent ~= nil or st.sent ~= nil then
        return
    end

    -- (2026-12-21) sent at another monster for its pact, and that one sleeps now: SquadPetAttack leaves an avatar that fights
    -- where it is, so it woke it again
    if fighting then
        pcall(function()
            local foe = pet:getTarget()
            if foe == nil or foe:getID() == target:getID() or not S.asleep(foe) then
                return
            end

            if settings.engage and not byRules then
                mob:petAttack(target)
            else
                mob:petRetreat()
            end
        end)
    end

    -- (2026-11-30) default avatar None: the pact is done (and the moment for the next rule's pact of this avatar is over):
    -- released, so no upkeep is paid between pacts. An order of yours ("Lina Garuda") keeps it while it holds.
    if noneChoice and not byRules and not manualHold(mob, now) and now >= mob:getLocalVar('SMN_RETURN_GRACE') then
        S.release(mob, 'pact done')
        return
    end

    -- (B8) back to a fixed choice once the rule's pact is done
    if not byRules and S.restoreChoice(mob, master, rules, settings, level, has, now, fighting, target) then
        return
    end

    local choice = S.choiceOf(mob, master)

    -- Auto: a new fight against something weak to another element brings that avatar, if it can pay for it
    -- (2026-12-11) also after a pact borrowed another avatar (SMN_BORROWED, progressIntent): then not before the Rule Set's
    -- next rule had its moment (SMN_RETURN_GRACE), but without the switch hold, as a fixed choice comes back (restoreChoice).
    -- While a hold is on, the enemy is not marked as looked at: Auto looks again on a later tick (before, a switch the hold
    -- stopped was never tried again in that fight).
    if fighting and not byRules and choice == 0 and not manualHold(mob, now) and mob:getLocalVar('SMN_LAST_TGT') ~= target:getID() then
        local borrowed = mob:getLocalVar('SMN_BORROWED') == 1
        local holdUntil = borrowed and mob:getLocalVar('SMN_RETURN_GRACE') or mob:getLocalVar('SMN_SWAP_NEXT')
        if now >= holdUntil then
            mob:setLocalVar('SMN_LAST_TGT', target:getID())
            mob:setLocalVar('SMN_BORROWED', 0)
            -- (2026-12-11) by S.elementScore: a switch only for an element at least one resistance rank weaker than the
            -- current avatar's (a tie keeps the avatar that is out)
            local best = S.betterAvatar(target, level, has, current)
            if best then
                if S.switchTo(mob, best, now, has, borrowed and 'weakness, after the pact' or 'weakness', 2 * math.max(0, S.netUpkeep(mob, best))) then
                    return
                end
            end
        end
    end

    -- (owner, 2026-12-07: no built-in pact choice) a mate with a Rule Set (its own or the Stock set) uses a Blood Pact only by
    -- a rule: of its set, or of its Summoner section. The built-in wards and Rage below run only for a mate with no set at
    -- all (no Stock sets file); Rage / Ward mode "Auto" then means the same as "Rules only".
    if mob:getLocalVar('SQUAD_HAS_SET') == 1 then
        return
    end

    local hasWardRules, hasRageRules = false, false
    for _, r in ipairs(rules) do
        local e = S.PACTS[r.pact]
        hasWardRules = hasWardRules or (r.on and e ~= nil and e[2] == 'ward')
        hasRageRules = hasRageRules or (r.on and e ~= nil and e[2] == 'rage')
    end

    -- built-in wards (Ward mode Auto and no Ward rules)
    if settings.ward == 0 and not hasWardRules and not fromSet and now >= mob:getLocalVar('SQUAD_WARD_NEXT') and (fighting or settings.idle) then
        local name, aim, entry = S.chooseWard(mob, pet, master, fighting and target or nil, level, current, now, not fighting)
        if name then
            local key = entry[4] ~= 'enemy' and reserveKey(entry, abilityId(name)) or nil
            if key == nil or S.reserve(master, key, mateId, now, S.PENDING_SECONDS + 2) then
                if dispatch(mob, pet, name, aim, now, key) then
                    return
                end

                S.unreserve(master, key, mateId)
            end
        end
    end

    -- built-in Rage (Rage mode Auto and no Rage rules): only with the MP left over after the protected rules
    if fighting and settings.rage == 0 and not hasRageRules and not fromSet and now >= mob:getLocalVar('SQUAD_BP_NEXT') then
        local rage = current and S.bestRage(current, level)
        if rage then
            if mob:getMP() - S.pactCost(mob, rage) < S.protectedReserve(mob, rules) then
                mob:setLocalVar('SQUAD_BP_NEXT', now + S.RETRY_STEP)
            else
                local sent, why = dispatch(mob, pet, rage, target, now, nil)
                if not sent then
                    -- (r4) waiting for the avatar: look again at the next tick
                    mob:setLocalVar('SQUAD_BP_NEXT', now + (why == 'waiting' and 1 or S.RETRY_STEP))
                end
            end
        end
    end
end

-- ---------------------------------------------------------------- entry points (squad.lua)
-- every combat tick of a SMN mate (petTick)
function S.combatTick(mob, master, target, now, has, defaultPick)
    if master == nil then
        return
    end

    local fighting = target ~= nil and target:isAlive()
    if fighting then
        mob:setLocalVar('SMN_FIGHT_AT', now)
    end

    plan(mob, master, fighting and target or nil, now, has, defaultPick, fighting)
end

-- the idle tick (you are not fighting): resting, release between pulls, support out of combat. At most once a second.
function S.idleTick(mob, master, now, has, defaultPick)
    if master == nil or mob:getLocalVar('SMN_IDLE_AT') == now then
        return
    end

    mob:setLocalVar('SMN_IDLE_AT', now)
    if mob:isEngaged() or master:isEngaged() then
        return -- (the combat tick has it)
    end

    if resting(mob) then
        S.onRest(mob, 'sitting')
        return
    end

    local settings = S.getSettings(master, mob:getLocalVar('SQUAD_ID'))
    local st = stateOf(mob)
    -- (r2, DEV 2026-11-26: "after a fight no release, it says Claw is on its way") the fight is over: a pact of the fight
    -- that is still pending, and an intent for a fight-only rule, end here (they were kept alive only by combat ticks),
    -- so the release between pulls is not blocked by them
    checkSent(mob, now, master)
    if st.intent and st.intent.engine then
        -- (2026-11-30) a Rule Set rule's pact: an "Out of combat" rule's buff goes on; a pact on a monster ends with the fight
        local okM, onMonster = pcall(function() return st.intent.aim ~= nil and st.intent.aim:isMob() end)
        if st.intent.kind ~= 'ward' or not okM or onMonster then
            cancelIntent(mob, master, 'the fight is over')
        end
    elseif st.intent then
        local r = S.getRules(master, mob:getLocalVar('SQUAD_ID'))[st.intent.rule]
        if r == nil or r.when == 'COMBAT' or st.intent.kind == 'rage' or not settings.idle then
            cancelIntent(mob, master, 'the fight is over')
        end
    end

    -- (2026-11-30) default avatar None: an avatar called for a pact between fights leaves when the pact is done
    -- (pets wholly in Gambits) with pet commands in its set, only a Release command sends the avatar away between fights
    local byRules = petByRules(mob)
    if currentAvatar(mob) and st.intent == nil and st.sent == nil and S.choiceOf(mob, master) == S.NONE
        and not byRules and not manualHold(mob, now) and now >= mob:getLocalVar('SMN_RETURN_GRACE') then
        S.release(mob, 'pact done')
        return
    end

    if not byRules and currentAvatar(mob) and st.intent == nil and st.sent == nil and now - mob:getLocalVar('SMN_FIGHT_AT') >= S.IDLE_RELEASE then
        local low = mob:getMaxMP() > 0 and mob:getMP() * 2 < mob:getMaxMP()
        if settings.between == 1 or (settings.between == 2 and low) then
            S.release(mob, 'between pulls')
            return
        end

        -- (B8) between fights, a fixed choice comes back after a rule switched away from it
        local okL, rules = pcall(S.getRules, master, mob:getLocalVar('SQUAD_ID'))
        if okL and S.restoreChoice(mob, master, rules, settings, mob:getMainLvl(), has, now, false, nil) then
            return
        end
    end

    -- support out of combat only where the avatar's upkeep is charged (an older xi_map would make it a free buff bot)
    -- (2026-11-30) and for a Rule Set's "Out of combat" pact rule on its way (the rule itself asked for it)
    -- (2026-12-10, Discord Jaymz "out of combat gambits fire in town") none of it in a town, as the engine's Out of combat
    -- rules there (CGambitsContainer::InTown)
    if (settings.idle or (st.intent ~= nil and st.intent.engine)) and S.engineReady() and not S.inTown(mob) then
        plan(mob, master, nil, now, has, defaultPick, false)
    end
end

-- (2026-12-10) the mate stands in a town: a zone whose type mask has City (xi.zoneType.CITY = 1)
function S.inTown(mob)
    local ok, mask = pcall(function()
        return mob:getZone():getTypeMask()
    end)

    mask = ok and tonumber(mask) or 0
    return mask % 2 == 1
end

-- (2026-12-10, Discord Jaymz "Avatars dismiss between fights on keep", D10) whether camp rest between fights should count the
-- mate's MP as "hurt". An avatar out costs MP every tick, so a Summoner keeping one is never at full MP: camp rest sat it
-- down right after each summon and the avatar had to go ("summon and dismiss in 0.4s"). With an avatar out, MP counts only
-- below the line its "Between pulls" choice keeps: Keep it out (or pets in Gambits) 25 %, Release when MP < 50% 50 %,
-- Release it: any missing MP, as before. Without an avatar: any missing MP, as before.
S.CAMP_REST_KEEP_MPP = 25
S.CAMP_REST_LOW_MPP  = 50

function S.campRestMpLow(mob, master)
    local maxMp = mob:getMaxMP()
    if maxMp <= 0 then
        return false
    end

    local mp = mob:getMP()
    if not currentAvatar(mob) or master == nil then
        return mp < maxMp
    end

    local okS, settings = pcall(S.getSettings, master, mob:getLocalVar('SQUAD_ID'))
    local between = (okS and type(settings) == 'table' and tonumber(settings.between)) or 0
    if between == 1 and not petByRules(mob) then
        return mp < maxMp -- (Release it: it goes between pulls anyway)
    end

    local line = (between == 2 and not petByRules(mob)) and S.CAMP_REST_LOW_MPP or S.CAMP_REST_KEEP_MPP
    return mp * 100 < maxMp * line
end

-- the mate sits down to rest: a player releases the avatar first; so does the mate (and calls none while it rests)
-- (2026-12-10, Discord Jaymz D10) why: which rest it is, shown in the log line ("released Carbuncle (resting: camp)"):
-- 'camp' (camp rest between fights), 'you rest' (sitting with you), 'in a fight' (Rest MP < x%), 'sitting' (it already sat)
function S.onRest(mob, why)
    cancelIntent(mob, mob:getMaster(), 'resting')
    if currentAvatar(mob) then
        S.release(mob, why and ('resting: ' .. tostring(why)) or 'resting')
    end
end

-- (2026-12-08, DEV r85: at a camp, "Out of combat: no Stoneskin -> Earthen Ward" called Titan four times before the pact
-- went off) a Blood Pact is on its way: one that was sent to the avatar, or one the mate means to use and can pay for now.
-- squad.lua restTick does not START a rest then: calling the avatar costs MP, so the mate was "hurt" the moment it had
-- called it, sat down, released the avatar and gave the pact up - again after every rest. A pact it cannot pay for does
-- not count (the rest is what gets it the MP).
function S.pactPending(mob)
    local st = S.state[mob:getID()]
    if st == nil then
        return false
    end

    if st.sent ~= nil then
        return true
    end

    return st.intent ~= nil and mob:getMP() >= S.pactCost(mob, st.intent.name)
end

-- ---------------------------------------------------------------- your orders and the Gambits avatar setting
-- set a mate's avatar (idx nil = Auto, S.KEEP = keep the current one). manual = a chat or command order (it wins for
-- S.MANUAL_SECONDS); the Gambits setting is not an order. Naming the avatar that is out changes nothing.
-- orderOnly: said in party chat. The saved choice stays and comes back when the order is over ("auto" ends it).
function S.setChoice(player, mateId, mateName, idx, outMate, has, manual, orderOnly)
    if not orderOnly then
        player:setCharVar(S.choiceVar(mateId), idx or 0)
    end

    if outMate and not S.AVATARS[idx] then
        outMate:setLocalVar('SMN_ORDER', orderOnly and idx or 0)
    end

    local now = nowSecs()
    if idx == nil then
        if outMate then
            outMate:setLocalVar('SMN_MANUAL_UNTIL', 0)
        end

        if player:getCharVar(S.choiceVar(mateId)) ~= 0 then
            if outMate then
                outMate:setLocalVar('SMN_SWAP_NEXT', now)
            end

            return string.format('%s goes back to its own avatar setting.', mateName)
        end

        if outMate then
            outMate:setLocalVar('SMN_SWAP_NEXT', now + S.SWAP_SECONDS) -- (Auto again, but not this very moment)
        end

        return string.format('%s picks the avatar by itself (Auto).', mateName)
    elseif idx == S.KEEP then
        return string.format('%s keeps the avatar it has.', mateName)
    elseif idx == S.NONE then
        return string.format('%s calls an avatar only for a Blood Pact and releases it afterwards.', mateName)
    end

    local name = S.AVATARS[idx]
    if outMate ~= nil then
        -- During a release, only a successful summon may restart automatic
        -- calls. A refused chat order must not outlive that release either.
        local alreadyOut = currentAvatar(outMate) == name
        local ok, why = S.switchTo(outMate, name, now, has, 'your order', 0)
        if not ok and manual and outMate:getLocalVar('SMN_RELEASED_UNTIL') > now then
            return string.format('%s keeps the avatar released (%s).', mateName, why)
        end

        outMate:setLocalVar('SMN_ORDER', orderOnly and idx or 0)
        if manual then
            outMate:setLocalVar('SMN_MANUAL_UNTIL', now + S.MANUAL_SECONDS)
            outMate:setLocalVar('SMN_RELEASED_UNTIL', 0)
            cancelIntent(outMate, player, 'your order')
        end

        if alreadyOut then
            return string.format('%s already has %s out.', mateName, pretty(name))
        elseif not ok then
            return string.format('%s will bring %s when it can (%s).', mateName, pretty(name), why)
        end
    end

    return string.format('%s will bring %s.', mateName, pretty(name))
end

-- "release": the avatar leaves for S.RELEASE_SECONDS (no summon, no intent in that time)
function S.orderRelease(player, mate)
    local now = nowSecs()
    cancelIntent(mate, player, 'your order')
    mate:setLocalVar('SMN_RELEASED_UNTIL', now + S.RELEASE_SECONDS)
    mate:setLocalVar('SQUAD_PET_NEXT', now + S.RELEASE_SECONDS)
    mate:setLocalVar('SMN_MANUAL_UNTIL', now + S.RELEASE_SECONDS)
    mate:setLocalVar('SMN_ORDER', 0)
    S.release(mate, 'your order')
end

-- party chat: "Ayame Ifrit", "Ifrit" (the first Summoner out), "all Shiva", "release", "Ayame auto", "avatar auto".
-- words = the line after the mate's name was taken off. true = handled.
function S.chat(player, askedMates, everyone, named, words, has)
    local smns = {}
    for _, m in ipairs(askedMates) do
        if m:getMainJob() == xi.job.SMN then
            smns[#smns + 1] = m
        end
    end

    if #smns == 0 or #words == 0 or #words > 2 then
        return false
    end

    local line = table.concat(words, ' ')
    local idx, auto, release = S.indexOf(words[#words]), false, false
    if line == 'avatar auto' or (named and line == 'auto') then
        auto = true
    elseif line == 'release' or line == 'release avatar' then
        release = true
    elseif idx == nil or (#words == 2 and words[1] ~= 'avatar' and words[1] ~= 'summon' and words[1] ~= 'call') then
        return false
    end

    local targets = everyone and smns or { smns[1] }
    for _, m in ipairs(targets) do
        local mateName = m:getPacketName()
        if release then
            S.orderRelease(player, m)
            player:printToPlayer(string.format('%s releases the avatar for a minute.', mateName))
        else
            player:printToPlayer(S.setChoice(player, m:getLocalVar('SQUAD_ID'), mateName, (not auto) and idx or nil, m, has, true, true))
        end
    end

    return true
end

-- !squad avatar [mate] [avatar|auto|keep]
function S.command(player, squad, mateWord, avatarWord, outMates, has)
    local function list()
        local parts = {}
        for _, mate in ipairs(squad or {}) do
            if mate.mjob == xi.job.SMN then
                local idx = player:getCharVar(S.choiceVar(mate.id))
                parts[#parts + 1] = string.format('%s: %s', mate.name,
                    idx == S.KEEP and 'Keep' or (S.AVATARS[idx] and pretty(S.AVATARS[idx]) or 'Auto'))
            end
        end
        return #parts > 0 and table.concat(parts, ', ') or 'No Summoner in your squad.'
    end

    if mateWord == nil or mateWord == '' then
        player:printToPlayer('Avatars: ' .. list() .. '. Use !squad avatar <mate> <carbuncle|ifrit|titan|leviathan|garuda|shiva|ramuh|fenrir|diabolos|auto|keep>.')
        return
    end

    local mate = nil
    for _, m in ipairs(squad or {}) do
        if string.lower(m.name) == string.lower(mateWord) then
            mate = m
        end
    end

    if mate == nil then
        player:printToPlayer('No squad mate called ' .. mateWord .. '.')
        return
    end

    local word = string.lower(avatarWord or '')
    local idx = S.indexOf(word)
    if word == 'keep' then
        idx = S.KEEP
    elseif word ~= 'auto' and idx == nil then
        player:printToPlayer('Pick one of: carbuncle, ifrit, titan, leviathan, garuda, shiva, ramuh, fenrir, diabolos, auto, keep.')
        return
    end

    local out = outMates and outMates[mate.id] or nil
    player:printToPlayer(S.setChoice(player, mate.id, mate.name, idx, out, has, true))
end

-- ---------------------------------------------------------------- Gambits (gambits_squad.lua)
-- the pacts a mate could be told to use: { name, avatar, level, kind, aim, effect, usable (level and pact) }
-- holder: whose merits count (S.merited)
function S.catalog(level, has, holder)
    local out = {}
    for _, n in ipairs(S.PACT_LIST) do
        local p = S.PACTS[n]
        if abilityId(n) then
            out[#out + 1] = { name = n, avatar = p[1], level = p[3], kind = p[2], aim = p[4], effect = p.effect,
                              usable = S.allowed(p[1], level, has) == true and level >= p[3] and S.merited(n, nil, nil, holder) }
        end
    end

    return out
end

-- what a called mate is doing now (the Gambits status line)
function S.live(mob)
    if mob == nil then
        return nil
    end

    local st = S.state[mob:getID()] or {}
    return { avatar = currentAvatar(mob), intent = st.intent and st.intent.name or nil, sent = st.sent and st.sent.name or nil,
             mp = mob:getMP(), maxmp = mob:getMaxMP(), pacts = mob:getLocalVar('SMN_PACTS') }
end

-- true when the map server charges perpetuation and has no avatar TP moves (squad.cpp marker)
function S.engineReady()
    return type(rawget(_G, 'SquadSmnEngine')) == 'function'
end

return S
