-----------------------------------
-- Gambits decision making system
-----------------------------------

ai = ai or {}

-- Target
ai.target =
{
    SELF                       = 0,
    PARTY                      = 1,
    TARGET                     = 2,
    MASTER                     = 3,
    TANK                       = 4,
    MELEE                      = 5,
    RANGED                     = 6,
    CASTER                     = 7,
    TOP_ENMITY                 = 8,
    CURILLA                    = 9, -- Special case for Rainemard
    PARTY_DEAD                 = 10,
    PARTY_MULTI                = 11,
    TRIGGER_SELF_ACTION_TARGET = 12, -- Triggers get checked on the trust but the action target is the battleTarget
    TRIGGER_TARGET_ACTION_SELF = 13, -- Triggers get checked on the battleTarget but the action target is the trust
    PARTY_LOWEST_HPP           = 14, -- (XI: Forever Offline) like PARTY, tried from the lowest HP% up
    ENEMY_ADD                  = 15, -- (XI: Forever Offline, F21) the nearest awake add fighting the party (not its combat target)
    HEALER                     = 16, -- (XI: Forever Offline, 2026-12-03) the party members with the role Healer (else White Mage)
    PARTY_FALLEN               = 17, -- (XI: Forever Offline, 2026-12-13) a knocked out party member to Raise
    -- (XI: Forever Offline, alliances) 40 to 49 are reserved for the alliance work; upstream keeps counting up from 18
    MAIN_TANK                  = 40, -- (XI: Forever Offline, alliances) the main tank of the tanks role (the lowest ALLY_TANK alive)
    OFF_TANK                   = 41, -- (XI: Forever Offline, alliances) the off tanks, in their order
}
ai.t = ai.target

-- Logic
ai.logic =
{
    AND = 0,
}

ai.logic.OR = setmetatable(
    { value = 1 },
    {
        __call = function(self, ...)
            local args = { ... }
            local conditions = {}

            for _, condition in ipairs(args) do
                if type(condition) == 'table' then
                    table.insert(conditions, condition)
                else
                    error('ai.logic.OR expects only tables as arguments, got ' .. type(condition))
                end
            end

            return {
                logic = self.value,
                conditions = conditions,
            }
        end,
    }
)
ai.l = ai.logic

-- Condition
ai.condition =
{
    ALWAYS             = 0,
    HPP_LT             = 1,
    HPP_GTE            = 2,
    MPP_LT             = 3,
    MPP_GTE            = 4,
    TP_LT              = 5,
    TP_GTE             = 6,
    LVL_LT             = 7,
    LVL_GTE            = 8,
    STATUS             = 9,
    NOT_STATUS         = 10,
    STATUS_FLAG        = 11,
    HAS_TOP_ENMITY     = 12,
    NOT_HAS_TOP_ENMITY = 13,
    SC_AVAILABLE       = 14,
    NOT_SC_AVAILABLE   = 15,
    MB_AVAILABLE       = 16,
    READYING_WS        = 17,
    READYING_MS        = 18,
    READYING_JA        = 19,
    CASTING_MA         = 20,
    CASTING_DEBUFF     = 21,
    RANDOM             = 22,
    NO_SAMBA           = 23,
    NO_STORM           = 24,
    PT_HAS_TANK        = 25,
    NOT_PT_HAS_TANK    = 26,
    IS_ECOSYSTEM       = 27,
    HP_MISSING         = 28,
    CASTING_ELEMENT_MA = 29,
    CAST_ELE_MA_SELF   = 30,
    CASTING_ELE_MA_AOE = 31,
    NEED_ELE_BAREFFECT = 32,
    NO_MAX_RUNE        = 33,
    HAS_RUNES          = 34,
    LUNGE_MB_AVAILABLE = 35,
    SUB_ANIMATION      = 36,
    JA_ON_COOLDOWN     = 37,
    VAL_URIEL_CHECK    = 38,
    TIMER              = 39, -- argument in seconds
    HAS_MP             = 40, -- (XI: Forever Offline) the target has an MP pool
    HAS_MP_MPP_LT      = 41, -- (XI: Forever Offline) like MPP_LT, false without an MP pool
    HAS_MP_MPP_GTE     = 42, -- (XI: Forever Offline) like MPP_GTE, false without an MP pool
    MOD_LT             = 43, -- (XI: Forever Offline) a modifier below a number: argument = mod id + number * 65536 (e.g. Utsusemi shadows)
    ENEMY_FAMILY       = 44, -- (XI: Forever Offline, F1) the enemy is of this monster family (xi.mobFamily, e.g. GOBLIN)
    PARTY_COUNT        = 45, -- (XI: Forever Offline, F2) party members (with a status) counted: filter | number << 16 | comparison << 24
    ENEMY_COUNT        = 46, -- (XI: Forever Offline, F2) monsters fighting the party near the target counted: hp | radius << 8 | number << 16 | comparison << 24
    ERASABLE           = 47, -- (XI: Forever Offline, F20) the target has an effect Erase can remove now (Erasable flag and a duration)
    WAKE               = 48, -- (XI: Forever Offline, F18) always true: marks a "Wake to act" rule (a mate resting in a fight runs only these)
    ENEMY_ECOSYSTEM    = 49, -- (XI: Forever Offline, 2026-11-29) the enemy is of this ecosystem (xi.ecosystem, e.g. UNDEAD, AQUAN)
    OUT_OF_COMBAT      = 50, -- (XI: Forever Offline, 2026-11-29) the mate is not fighting; the rule then also runs out of combat
    ROLL_BELOW         = 51, -- (XI: Forever Offline, 2026-11-30) the roll the target's Double-Up chance is for is below a number (2-11)
    ROLL_BELOW_LUCKY   = 52, -- (XI: Forever Offline, 2026-11-30) ... below its lucky number
    ROLL_UNLUCKY       = 53, -- (XI: Forever Offline, 2026-11-30) ... on its unlucky number
    ROLL_LUCKY         = 54, -- (XI: Forever Offline, 2026-12-01) ... on its lucky number
    ROLL_NOT_LUCKY     = 55, -- (XI: Forever Offline, 2026-12-01) ... a roll that is not on its lucky number
    IN_ROLE_TANK       = 56, -- (XI: Forever Offline, 2026-12-01) the target has the party role Tank (!squad partyrole, else the main job)
    IN_ROLE_MELEE      = 57, -- (XI: Forever Offline, 2026-12-01) ... Melee
    IN_ROLE_MAGE       = 58, -- (XI: Forever Offline, 2026-12-01) ... Mage (caster)
    IN_ROLE_RANGED     = 59, -- (XI: Forever Offline, 2026-12-01) ... Ranged
    NOT_IN_ROLE_TANK   = 60, -- (XI: Forever Offline, 2026-12-01) the target is a party member without the role Tank
    NOT_IN_ROLE_MELEE  = 61, -- (XI: Forever Offline, 2026-12-01) ... without Melee
    NOT_IN_ROLE_MAGE   = 62, -- (XI: Forever Offline, 2026-12-01) ... without Mage
    NOT_IN_ROLE_RANGED = 63, -- (XI: Forever Offline, 2026-12-01) ... without Ranged
    DISPELLABLE        = 64, -- (XI: Forever Offline, 2026-12-01) the target has an effect Dispel / Finale can remove now
    IN_ROLE_HEALER     = 65, -- (XI: Forever Offline, 2026-12-03) the target has the party role Healer
    NOT_IN_ROLE_HEALER = 66, -- (XI: Forever Offline, 2026-12-03) ... without Healer
    IMMUNE_TO          = 67, -- (XI: Forever Offline, 2026-12-03) the target (a monster) is immune to it: argument xi.immunity bits
    NOT_IMMUNE_TO      = 68, -- (XI: Forever Offline, 2026-12-03) ... is not immune to it
    PHYSICAL_IMMUNE    = 69, -- (XI: Forever Offline, 2026-12-03) the target takes no physical damage
    MAGIC_IMMUNE       = 70, -- (XI: Forever Offline, 2026-12-03) the target takes no magic damage
    PHYSICAL_TAKES     = 71, -- (XI: Forever Offline, 2026-12-05) the target takes physical damage (not fully immune)
    MAGIC_TAKES        = 72, -- (XI: Forever Offline, 2026-12-05) the target takes magic damage (not fully immune)
    ALSO_OUT_OF_COMBAT = 73, -- (XI: Forever Offline, 2026-12-05) marks an "Also out of combat" rule (ooc = true): it runs between fights too
    NOT_ENEMY_ECOSYSTEM = 74, -- (XI: Forever Offline, 2026-12-06) the enemy is NOT of this ecosystem ("not undead -> Drain")
    HAS_PET            = 75, -- (XI: Forever Offline, Gambits-only plan 2c) the target (the mate itself) has a living pet out
    NOT_HAS_PET        = 76, -- (XI: Forever Offline, Gambits-only plan 2c) ... has no pet out
    PET_FIGHTS_ENEMY   = 77, -- (XI: Forever Offline, Gambits-only plan 2c) ... its pet is fighting its enemy
    NOT_PET_FIGHTS_ENEMY = 78, -- (XI: Forever Offline, Gambits-only plan 2c) ... its pet is out but not on its enemy
    SC_PARTNER_READY   = 79, -- (XI: Forever Offline, Gambits-only plan 2b) another party member is ready to close a skillchain
    NOT_IN_MELEE_REACH = 80, -- (XI: Forever Offline, Gambits-only plan) the member is farther from its enemy than its melee reach
    IN_MELEE_REACH     = 81, -- (XI: Forever Offline, Gambits-only plan) ... within its melee reach
    REFRESH_EARLY      = 82, -- (XI: Forever Offline, 2026-12-08) marks a "Refresh early" rule (early = true): NOT_STATUS is also true when the effect is about to run out
    UNDER_TWO_HOUR          = 83, -- (XI: Forever Offline, 2026-12-10) the target has the effect of a 2-hour ability on (Chainspell, Mighty Strikes ...)
    WEAK_TO            = 84, -- (XI: Forever Offline, 2026-12-10) the target (a monster) takes more of a damage type: argument 1-13 (squad_weakness.h)
    RESISTS_TO         = 85, -- (XI: Forever Offline, 2026-12-10) ... takes less of it
    HATE_LT            = 86, -- (XI: Forever Offline, 2026-12-13) the member's enmity is below N % of the highest on its enemy
    HATE_GTE           = 87, -- (XI: Forever Offline, 2026-12-13) ... at least N % of it (100 = it has the most)
    ENEMY_NAMED        = 88, -- (XI: Forever Offline, 2026-12-13) the enemy has this name: argument squad_rulesets.lua R.nameHash
    NOT_ENEMY_NAMED    = 89, -- (XI: Forever Offline, 2026-12-13) ... has another name
    ENEMY_MOVE         = 90, -- (XI: Forever Offline, 2026-12-13) the enemy is readying or using this move: argument R.nameHash
    JA_READY           = 91, -- (XI: Forever Offline, 2026-12-16) that job ability's recast is not running: JA_ON_COOLDOWN turned round (argument: its id)
    -- (XI: Forever Offline, alliances) 150 to 179 are reserved for the alliance work; upstream keeps counting up from 91
    -- (XI: Forever Offline, alliances, 2026-12-13; squad_alliance.h) marks the engine keeps as the rule's own settings ...
    RULE_SCOPE         = 150, -- whom a party target may mean: 1-3 = that party of the alliance, 4 = the alliance
    TACTIC_IN          = 151, -- in play only while one of these tactics is on (bits of ALLY_TACTICS)
    TACTIC_NOT         = 152, -- out of play while one of these tactics is on
    IN_TURN            = 153, -- one member takes each event, by the role's turn order
    FREE_TWO_HOUR      = 154, -- a two-hour rule "hold two-hours" does not stop
    -- ... and conditions about the enemy (as for ENEMY_FAMILY)
    ENEMY_WATCH        = 155, -- it starts something on a watchlist: argument R.nameHash of the watchlist's name
    ENEMY_EFFECTS      = 156, -- it has one of up to three effects: argument R.effectsArg
    ENEMY_KILL_NEXT    = 157, -- it is the first of the kill order
    -- (XI: Forever Offline, alliances, 2026-12-14) what the Stock sets' alliance rows read
    NOT_FOUGHT         = 158, -- nobody of the alliance fights the target (a monster), and it is not the kill target
    READYING_MS_AOE    = 159, -- the target readies a TP move that hits an area (around itself or its target, or a cone)
    CASTING_MA_AOE     = 160, -- the target casts a spell that hits an area
    -- (XI: Forever Offline, alliances, 2026-12-14) the member's hate on its enemy is below N % of the tank's (squad_alliance.h
    -- HateBelowTank; the tank as the target MAIN_TANK means it)
    HATE_LT_TANK       = 161,
    MAIN_TANK_NOT_ON   = 162, -- (2026-12-17) nobody the target MAIN_TANK means fights the enemy, or the member is the main tank itself
    -- (XI: Forever Offline, 2026-12-27, the optional jobs; gambits_container.h)
    PET_FAR_FROM_ENEMY = 180, -- its pet (a luopan) stands farther than N yalms from the enemy it fights
    NO_RUNE_FOR_CAST   = 181, -- it has no rune against the element its enemy last cast
}
-- (XI: Forever Offline, F22) a condition about another subject than the rule's target: condition + subject * SUBJECT_STEP
-- (1 = the mate itself, 2 = the mate's combat target, 3 = the one that enemy attacks; squad_cond_subject.h)
ai.SUBJECT_STEP = 0x1000
ai.subject = { TARGET = 0, SELF = 1, ENEMY = 2, ENEMY_TARGET = 3, PET = 4 } -- (PET: Gambits-only plan 2c, the mate's own pet)
ai.c = ai.condition

-- Reaction
ai.reaction =
{
    ATTACK      = 0,
    RATTACK     = 1,
    MA          = 2,
    JA          = 3,
    WS          = 4,
    MS          = 5,
    ANIM_STRING = 6,
    PACT        = 7, -- (XI: Forever Offline, 2026-11-30) a Blood Pact of a squad Summoner's avatar (squad_pact_rule.h)
    ITEM        = 8, -- (XI: Forever Offline, 2026-12-03) "Use item": a squad mate uses an item on itself (squad_item_rule.lua)
    PET         = 9, -- (XI: Forever Offline, Gambits-only plan 2c) a pet command of a squad mate (squad_pet_rule.lua)
}
-- (XI: Forever Offline, Gambits-only plan 2c) the pet commands of ai.r.PET (the action's argument)
ai.pet = { CALL = 1, FIGHT = 2, HEEL = 3, REWARD = 4, REPAIR = 5, RELEASE = 6, MANEUVER = 7 }
ai.r = ai.reaction

-- Select
ai.select =
{
    HIGHEST             = 0,
    LOWEST              = 1,
    SPECIFIC            = 2,
    RANDOM              = 3,
    MB_ELEMENT          = 4, -- (XI: Forever Offline, F10) argument = the highest tier to burst with (0 = the best it has)
    SPECIAL_AYAME       = 5,
    SPECIAL_AUGUST      = 6,
    BEST_AGAINST_TARGET = 7,
    BEST_SAMBA          = 8,
    HIGHEST_WALTZ       = 9,
    ENTRUSTED           = 10,
    BEST_INDI           = 11,
    STORM_DAY           = 12,
    HELIX_DAY           = 13,
    EN_MOB_WEAKNESS     = 14,
    STORM_MOB_WEAKNESS  = 15,
    HELIX_MOB_WEAKNESS  = 16,
    DEF_BAR_ELEMENT     = 17,
    RUNE_DAY            = 18,
    RANDOM_ANIMATION    = 19,
    BEST_AOE_WEAKNESS   = 20, -- (XI: Forever Offline, 2026-11-29) the best -ga nuke of the enemy's weakest element
    SQUAD_PICK          = 21, -- (XI: Forever Offline, 2026-12-09) the spell is picked by Lua when the rule fires (squad_smart.lua: Cure to fit, Remove ailment)
}
ai.s = ai.select

-- TP Move Trigger
ai.tp =
{
    ASAP            = 0,
    RANDOM          = 1,
    OPENER          = 2,
    CLOSER          = 3,    -- Will Hold TP Indefinitely to close a SC
    CLOSER_UNTIL_TP = 4,    -- Will Hold TP to close a SC until a certain threshold
    -- (XI: Forever Offline, Gambits weapon skill settings; value = the TP threshold; all release at 3000 TP)
    OPEN_AT_TP       = 5,   -- Opens at the threshold when another party member has 1000 TP to close; never closes
    CLOSE_ONLY       = 6,   -- Closes an open skillchain from 1000 TP; otherwise waits
    OPEN_CLOSE_AT_TP = 7,   -- Closes from 1000 TP; otherwise opens like OPEN_AT_TP
    AT_TP            = 8,   -- Uses its weapon skill at the threshold, closing if it can
}
