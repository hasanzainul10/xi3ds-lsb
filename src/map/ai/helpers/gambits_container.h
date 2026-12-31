/*
===========================================================================

  Copyright (c) 2025 LandSandBoat Dev Teams

  This program is free software: you can redistribute it and/or modify
  it under the terms of the GNU General Public License as published by
  the Free Software Foundation, either version 3 of the License, or
  (at your option) any later version.

  This program is distributed in the hope that it will be useful,
  but WITHOUT ANY WARRANTY; without even the implied warranty of
  MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
  GNU General Public License for more details.

  You should have received a copy of the GNU General Public License
  along with this program.  If not, see http://www.gnu.org/licenses/

===========================================================================
*/

#pragma once

#include "common/cbasetypes.h"
#include "common/macros.h"

#include <common/types/hash_map.h>

#include "gambits_backoff.h"
#include "gambits_host.h"
#include "gambits_rule_note.h"
#include "squad_add_target.h"
#include "squad_alliance.h"

#include "ai/ai_container.h"
#include "ai/controllers/trust_controller.h"
#include "entities/char_entity.h"
#include "entities/trust_entity.h"
#include "mob_spell_container.h"
#include "status_effect.h"
#include "status_effect_container.h"

#include "data/enums/target_type.h"
#include <array>
#include <functional>
#include <optional>
#include <set>
#include <utility>

class CSpell;
class CWeaponSkill;

namespace gambits
{

enum class G_TARGET : uint16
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
    CURILLA                    = 9, // Special case for Rainemard
    PARTY_DEAD                 = 10,
    PARTY_MULTI                = 11,
    TRIGGER_SELF_ACTION_TARGET = 12,
    TRIGGER_TARGET_ACTION_SELF = 13,
    PARTY_LOWEST_HPP           = 14, // XI: Forever Offline: the living party member in range with the lowest HP% that matches
    // XI: Forever Offline (F21, 2026-11-27): the nearest awake add: a monster fighting the party that is not the party's
    // combat target, within the rule's spell reach, not reserved by another mate (squad_add_target.h)
    ENEMY_ADD                  = 15,
    // XI: Forever Offline (2026-12-03, Discord Zariyah): the party members with the role Healer (!squad partyrole, else White Mage)
    HEALER                     = 16,
    // XI: Forever Offline (2026-12-13, Discord krazy): a knocked out party member to Raise (squad_fallen_target.h). PARTY_DEAD
    // above stays as it is for the two trusts that use it
    PARTY_FALLEN               = 17,
    // XI: Forever Offline (alliances, 2026-12-13): the main tank and the off tanks, from the tanks role (the members' local var
    // ALLY_TANK: the lowest place alive is the main tank). With no tanks role: Main tank = the members with the party role
    // Tank, Off tank = nobody. Used with a scope: "Cure IV on Main tank, scope alliance".
    // Targets 40 to 49 are reserved for the alliance work; upstream keeps counting up from 18. A target id stays below 64:
    // AddGambit reads the bits above it as role filters.
    MAIN_TANK = 40,
    OFF_TANK  = 41,
};

enum class G_LOGIC : uint16
{
    AND = 0,
    OR  = 1,
};

enum class G_CONDITION : uint16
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
    TIMER              = 39, // condition_arg in seconds
    // XI: Forever Offline: MP conditions that are false for a target without an MP pool (max MP 0)
    HAS_MP             = 40,
    HAS_MP_MPP_LT      = 41,
    HAS_MP_MPP_GTE     = 42,
    // XI: Forever Offline (job expansion): a modifier of the target below a number. condition_arg = modifier id
    // (low 16 bits) | number << 16. E.g. Utsusemi shadows left (Mod::UTSUSEMI) below 2. Rule Sets may only name the
    // modifiers squad_rulesets.lua R.MODS lists (UTSUSEMI, BLINK).
    MOD_LT             = 43,
    // XI: Forever Offline (F1, 2026-11-25): the enemy is a monster of this family (condition_arg = family id, data/ecosystems.yaml,
    // xi.mobFamily: Goblin 58). The enemy is the rule's target when that is a monster, else the mate's battle target, so a rule
    // for yourself or the party can ask about the enemy ("Goblin -> Barfira"). False with no enemy.
    ENEMY_FAMILY       = 44,
    // XI: Forever Offline (F2, 2026-11-25): counts. condition_arg = filter (low 16 bits) | number << 16 (8 bits) | comparison << 24
    // (0 at least, 1 exactly, 2 at most, 3 more than, 4 fewer than: squad_threat.h CountMatches).
    // PARTY_COUNT filter: a status effect id the member has (0 = every member, 0xFFFE = asleep: Sleep, Sleep II or Lullaby).
    //   Counted: living party members (you, the party, the mates) in this zone within PartyCountReach of the mate, the mate included.
    // ENEMY_COUNT filter: HP% the monster must be above (low 8 bits, 0 = any) | radius in yalms (bits 8-15, 0 = 10) around the
    //   mate's battle target. Counted: the monsters fighting the party (squad_threat.h, CTrustController::PartyFoes), the target
    //   included; monsters that are only standing nearby are not. 0 with no enemy.
    PARTY_COUNT        = 45,
    ENEMY_COUNT        = 46,
    // XI: Forever Offline (F20, 2026-11-27): the target has an effect Erase can remove now (CStatusEffectContainer::
    // HasErasableEffect: the Erasable flag and a duration, so a permanent effect never triggers it). No argument.
    ERASABLE           = 47,
    // XI: Forever Offline (F18, 2026-11-27): always true; marks a rule "Wake to act": a mate resting in a fight runs only
    // these rules (squad.lua adds it to a Rule Set rule with wake = true). An older xi_map makes it false: the rule never runs.
    WAKE               = 48,
    // XI: Forever Offline (2026-11-29, Discord "Gambit Condition to check Ecosystem"): the enemy belongs to this ecosystem
    // (condition_arg = xi::Ecosystem, xi.ecosystem: AQUAN, UNDEAD ...). The enemy as for ENEMY_FAMILY: the rule's target when it
    // is a monster, else the mate's battle target ("Undead -> Holy Circle", "Aquan -> Barwatera"). False with no enemy.
    ENEMY_ECOSYSTEM    = 49,
    OUT_OF_COMBAT      = 50, // XI: Forever Offline (2026-11-29): the mate is not engaged; such a rule also runs in the out-of-combat pass
    // XI: Forever Offline (2026-11-30, squad Corsair Gambits): the target (the Corsair itself: Self) has a Double-Up chance and the
    // roll it is for (squad_roll_pick.h) is below a number (condition_arg 2-11), below its lucky number, or on its unlucky number.
    // "Self: Roll below 9 -> Double-Up" Double-Ups until 9 or more. False with no Double-Up chance.
    ROLL_BELOW         = 51,
    ROLL_BELOW_LUCKY   = 52,
    ROLL_UNLUCKY       = 53,
    // XI: Forever Offline (2026-12-01, Discord Syfin): the roll is / is not its lucky number ("Double-Up below 6 but stop on 4")
    ROLL_LUCKY         = 54,
    ROLL_NOT_LUCKY     = 55,
    // XI: Forever Offline (2026-12-01, Discord Neet / Jaymz): the subject has a party role (the role targets' roles: a
    // !squad partyrole setting, else the main job). With the subject "its enemy's target" (squad_cond_subject.h):
    // "Enemy | Its enemy's target: is a Mage -> Provoke".
    IN_ROLE_TANK       = 56,
    IN_ROLE_MELEE      = 57,
    IN_ROLE_MAGE       = 58,
    IN_ROLE_RANGED     = 59,
    // XI: Forever Offline (2026-12-01, the owner) the subject is a party member WITHOUT that role ("Its enemy's target is not a
    // Tank -> Provoke"). False on a monster, as the roles above.
    NOT_IN_ROLE_TANK   = 60,
    NOT_IN_ROLE_MELEE  = 61,
    NOT_IN_ROLE_MAGE   = 62,
    NOT_IN_ROLE_RANGED = 63,
    // XI: Forever Offline (2026-12-01, the owner) the target has an effect Dispel / Finale can remove now (HasDispelableEffect:
    // the Dispelable flag and a duration), the counterpart of ERASABLE. No argument. "Its enemy: has a dispellable buff".
    DISPELLABLE        = 64,
    // XI: Forever Offline (2026-12-03) the role Healer, as IN_ROLE_* / NOT_IN_ROLE_* above
    IN_ROLE_HEALER     = 65,
    NOT_IN_ROLE_HEALER = 66,
    // XI: Forever Offline (2026-12-03, Discord Jaymz; S4) the subject (a monster) cannot be given this effect: argument = the
    // effect id (xi::StatusEffect), read from its immunities (the IMMUNITY flags) and resistance-to-effect mods. "Its enemy:
    // is immune to Slow". NOT_IMMUNE_TO is the opposite. PHYSICAL_IMMUNE / MAGIC_IMMUNE: it takes no physical / magic damage.
    IMMUNE_TO          = 67,
    NOT_IMMUNE_TO      = 68,
    PHYSICAL_IMMUNE    = 69,
    MAGIC_IMMUNE       = 70,
    // XI: Forever Offline (2026-12-05, Discord Jaymz: "I expected takes magic dmg / is magic immune") the opposites: the subject
    // (a monster) takes physical / magic damage (it is not fully immune to it; a party member: always)
    PHYSICAL_TAKES     = 71,
    MAGIC_TAKES        = 72,
    // XI: Forever Offline (2026-12-05, Discord Tetsu / Akiraheaven) the mark of an "Also out of combat" rule (the editor's
    // checkbox, Rule Set ooc = true): the rule runs in fights as before and also in the out-of-combat pass, as an
    // OUT_OF_COMBAT rule does there. True in a fight; between fights false only while the squad is still coming out.
    ALSO_OUT_OF_COMBAT = 73,
    // XI: Forever Offline (2026-12-06, the owner: Stock DRK "Drain, not on undead") the enemy is NOT of this ecosystem, the
    // opposite of ENEMY_ECOSYSTEM (the same enemy). False with no enemy, as ENEMY_ECOSYSTEM.
    NOT_ENEMY_ECOSYSTEM = 74,
    // XI: Forever Offline (Gambits-only plan, phase 2c: pets as Rule Set rows) the target (the mate itself: Self) has / has no
    // living pet out (jug pet, wyvern, avatar, automaton). "Self: has no pet -> Call".
    HAS_PET     = 75,
    NOT_HAS_PET = 76,
    // ... its pet is / is not fighting the enemy the target fights. NOT_ is true only with a pet out and an enemy to send it
    // at ("Self: its pet is not on its enemy -> Fight"); both are false without a pet or without an enemy.
    PET_FIGHTS_ENEMY     = 77,
    NOT_PET_FIGHTS_ENEMY = 78,
    // XI: Forever Offline (Gambits-only plan, phase 2b: weapon skills as Rule Set rows) another party member is ready to close
    // a skillchain this member opens now (PotentialCloserReady: alive, near the enemy, 1000 TP, and weapon skill rules or a
    // setting that closes; a player counts with the TP). "Self: TP >= 1000 + a partner can close -> Weapon skill".
    SC_PARTNER_READY = 79,
    // XI: Forever Offline (Gambits-only plan: ranged attacks as a Stock row) this member stands farther from its enemy than
    // its melee reach / within it. Both false without an enemy. "Enemy: I am out of melee reach -> Ranged attack" (a mate set
    // to a range with a bow shoots; one that fights up close does not).
    NOT_IN_MELEE_REACH = 80,
    IN_MELEE_REACH     = 81,
    // XI: Forever Offline (2026-12-08, Discord blitz: "refresh a buff before it wears off") always true: it marks a "Refresh
    // early" rule (Rule Set early = true). On such a rule a NOT_STATUS condition is also true when the effect is on but runs
    // out within the cast time of the rule's spell + 2 s, so a song, roll or Haste is renewed before it drops.
    REFRESH_EARLY = 82,
    // XI: Forever Offline (2026-12-10, Discord Phenomffxi "Gambit - Enemy 2hr") the subject has the effect of a 2-hour ability on
    // (Mighty Strikes, Hundred Fists, Manafont, Chainspell, Perfect Dodge, Invincible, Blood Weapon, Soul Voice, Eagle Eye
    // Shot, Meikyo Shisui, Astral Flow, Spirit Surge, Azure Lore, Overdrive, Trance): "Enemy: is under a 2-hour -> Stun".
    UNDER_TWO_HOUR = 83,
    // XI: Forever Offline (2026-12-10, Discord arioch "Gambits for weakness types") the subject (a monster) takes more / less
    // of a damage type than normal; argument = squad::weakness::Type (1 slashing ... 13 dark). From its family's data (the
    // *_SDT mods, UDMGMAGIC, and the elemental resistance rank). Not a monster: both false.
    WEAK_TO    = 84,
    RESISTS_TO = 85,
    // XI: Forever Offline (2026-12-13) how close this member is to taking the monster's attention: its enmity is below / at least
    // condition_arg percent of the highest on the monster's list (it has the most itself = 100). The monster as for ENEMY_FAMILY:
    // the rule's target when it is one, else the member's battle target. Both false with no enemy.
    HATE_LT  = 86,
    HATE_GTE = 87,
    // XI: Forever Offline (2026-12-13) that monster has / does not have this name; condition_arg = the name's hash
    // (squad_enemy_name.h HashName). The name players see, or the one in the data files. Both false with no enemy.
    ENEMY_NAMED     = 88,
    NOT_ENEMY_NAMED = 89,
    // XI: Forever Offline (2026-12-13) that monster is readying or using this move (hash of the move's name): from "readies" until
    // the move's animation is over, so an instant move (a monster's Hundred Fists) is seen too.
    ENEMY_MOVE = 90,
    // XI: Forever Offline (2026-12-16, Discord mark devlin: "a condition to delay the weapon skill until SATA is ready") the
    // opposite of JA_ON_COOLDOWN: that ability's recast is not running (the same check, IsAbilityOnRecast); condition_arg = its id
    JA_READY = 91,
    // XI: Forever Offline (alliances). Conditions 150 to 179 are reserved for the alliance work; upstream keeps counting up
    // from 91. The numbers travel only inside the server (Lua ai.c -> addGambit); Rule Sets, share codes and the editor
    // protocol carry the names.
    // (alliances, 2026-12-13, squad_alliance.h) Five marks, always true, that AddGambit takes out of the
    // rule and keeps as the rule's own settings (an older xi_map makes them false: such a rule never runs there):
    //   RULE_SCOPE     whom a party target may mean: 1-3 = that party of the alliance, 4 = the whole alliance (0: own party)
    //   TACTIC_IN      the rule is in play only while one of these tactics is on (bits of the member's ALLY_TACTICS)
    //   TACTIC_NOT     the rule is out of play while one of these tactics is on
    //   IN_TURN        one member takes each event, by the role's turn order; the others step back
    //   FREE_TWO_HOUR  a two-hour rule that fires on its own: the "hold two-hours" call does not stop it
    RULE_SCOPE    = 150,
    TACTIC_IN     = 151,
    TACTIC_NOT    = 152,
    IN_TURN       = 153,
    FREE_TWO_HOUR = 154,
    // the enemy (as for ENEMY_FAMILY) starts something on a watchlist: a TP move readied, a spell started, an ability used,
    // matched by name. condition_arg = the hash of the watchlist's name; the names on it are the member's local vars
    // "ALLY_WL_<list hash>_<name hash>" (gambits_member.lua writes them from the plan's watchlists).
    ENEMY_WATCH = 155,
    // that enemy has one of up to three effects (condition_arg: effect ids, 10 bits each): "has Chainspell or Manafont -> Stun"
    ENEMY_EFFECTS = 156,
    // that enemy is the kill target (the first alive in the kill order, ALLY_KILL); false with no kill order
    ENEMY_KILL_NEXT = 157,
    // XI: Forever Offline (alliances, 2026-12-14, the Stock sets' alliance rows; Lua R.ALLY_STOCK_NAMES):
    //   NOT_FOUGHT       the target (a monster) is not fought by anyone of the alliance (SomebodyFights) and is not the kill target
    //   READYING_MS_AOE  the target readies a TP move that hits an area or a cone (the mob skill data's aoe)
    //   CASTING_MA_AOE   the target casts a spell that hits an area
    NOT_FOUGHT      = 158,
    READYING_MS_AOE = 159,
    CASTING_MA_AOE  = 160,
    // XI: Forever Offline (alliances, 2026-12-14, the owner: the player gets the tool) "My hate below N% of the tank's": this
    // member's enmity on the monster (as for HATE_LT) is below condition_arg percent of the tank's enmity on it. The tank: whom
    // the target MAIN_TANK means (MainTankPlace, IsMainTank), looked for in the whole alliance. squad_alliance.h HateBelowTank
    // has the edge cases: no tank standing = HATE_LT; the member is the tank = true; the tank has no enmity on it = false.
    HATE_LT_TANK = 161,
    // XI: Forever Offline (2026-12-17, the owner: no hidden block) "the main tank is not on this monster": nobody whom the target
    // MAIN_TANK means fights this member's enemy (as for ENEMY_FAMILY), or the member is the main tank itself. The Stock
    // Alliance sets' Provoke, Flash and Shield Bash rows carry it. False with no enemy.
    MAIN_TANK_NOT_ON = 162,
    // XI: Forever Offline (2026-12-27, the optional jobs; from 180: clear of the alliance block and of upstream's own count)
    // The subject's pet (a Geomancer's luopan) stands farther than N yalms from the enemy the subject fights; false without
    // a pet or an enemy. The subject has no rune against the element its enemy last cast; false until it has cast one.
    PET_FAR_FROM_ENEMY = 180,
    NO_RUNE_FOR_CAST   = 181,
};

enum class G_REACTION : uint16
{
    ATTACK      = 0,
    RATTACK     = 1,
    MA          = 2,
    JA          = 3,
    WS          = 4,
    MS          = 5,
    ANIM_STRING = 6,
    // XI: Forever Offline (2026-11-30, Rule Set pact rules): a Blood Pact. The squad Summoner's avatar uses it, not the mate: the
    // engine asks squad_summoner.lua (listener SQUAD_PACT_REQUEST), which summons / switches / waits as needed (squad_pact_rule.h)
    PACT = 7,
    // XI: Forever Offline (2026-12-03, squad bags step 5, D14): "Use item" - a squad mate uses an item on itself (a medicine,
    // a juice). argument = the item id. The engine asks squad_item_rule.lua (listener SQUAD_ITEM_REQUEST), which takes it out
    // of the mate's bag (level 3) or what was traded to it (levels 1-2) and answers in SQUAD_ITEM_USED.
    ITEM = 8,
    // XI: Forever Offline (Gambits-only plan, phase 2c): a pet command of a squad mate (argument: 1 call, 2 fight, 3 heel,
    // 4 reward, 5 repair, 6 release, 7 maneuver). Squad pets are the squad's own (SquadSpawnPet), not the job abilities, so the
    // engine asks squad_pet_rule.lua (listener SQUAD_PET_REQUEST), which carries it out by the game's rules (a jug from the
    // bag, the automaton's build, recasts) and answers in SQUAD_PET_DONE.
    PET = 9,
};

enum class G_SELECT : uint16
{
    HIGHEST             = 0,
    LOWEST              = 1,
    SPECIFIC            = 2,
    RANDOM              = 3,
    MB_ELEMENT          = 4,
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
    BEST_AOE_WEAKNESS   = 20, // XI: Forever Offline (2026-11-29): the best -ga nuke of the enemy's weakest element (BestAoeAgainstWeakness)
    SQUAD_PICK          = 21, // XI: Forever Offline (2026-12-09): Lua picks the spell when the rule fires (SquadPickSpell; squad_smart.lua)
};

enum class G_TP_TRIGGER : uint16
{
    ASAP            = 0,
    RANDOM          = 1,
    OPENER          = 2,
    CLOSER          = 3, // Will Hold TP Indefinitely to close a SC
    CLOSER_UNTIL_TP = 4, // Will Hold TP to close a SC until a certain threshold
    // XI: Forever Offline (Gambits weapon skill settings). tp_value = the threshold (1000-3000). At 3000 TP each of these
    // always uses a weapon skill (the engine's forced release), falling back to the opening pick when nothing closes.
    OPEN_AT_TP       = 5, // Opens only: own TP >= value, no skillchain effect on the target, another party member ready to close
    CLOSE_ONLY       = 6, // Closes only: an open skillchain window, from 1000 TP (value not used); otherwise waits
    OPEN_CLOSE_AT_TP = 7, // Closes a window from 1000 TP; otherwise opens like OPEN_AT_TP
    AT_TP            = 8, // Own TP >= value, whatever the others do: closes a window if it can, otherwise still uses its skill
};

struct Predicate_t
{
    G_CONDITION condition{};
    uint32      condition_arg;

    Predicate_t()
    : condition_arg(0)
    {
    }

    Predicate_t(G_CONDITION _condition, uint32 _condition_arg)
    : condition(_condition)
    , condition_arg(_condition_arg)
    {
    }

    auto parseInput(const std::string& key, uint32 value) -> bool
    {
        if (key.compare("condition") == 0)
        {
            condition = static_cast<G_CONDITION>(value);
        }
        else if (key.compare("argument") == 0)
        {
            condition_arg = value;
        }
        else
        {
            // TODO: Log error
            return false;
        }
        return true;
    }
};

struct PredicateGroup_t
{
    G_LOGIC                  logic;
    std::vector<Predicate_t> predicates;

    PredicateGroup_t(G_LOGIC _logic, std::vector<Predicate_t> _predicates)
    : logic(_logic)
    , predicates(std::move(_predicates))
    {
    }
};

struct Action_t
{
    G_REACTION reaction;
    G_SELECT   select;
    uint32     select_arg = 0;

    Action_t(G_REACTION reaction, G_SELECT select, uint32 select_arg)
    : reaction(reaction)
    , select(select)
    , select_arg(select_arg)
    {
    }

    auto parseInput(const std::string& key, uint32 value) -> bool
    {
        if (key.compare("reaction") == 0)
        {
            reaction = static_cast<G_REACTION>(value);
        }
        else if (key.compare("select") == 0)
        {
            select = static_cast<G_SELECT>(value);
        }
        else if (key.compare("argument") == 0)
        {
            select_arg = value;
        }
        else
        {
            // TODO: Log error
            return false;
        }
        return true;
    }
};

struct Gambit_t
{
    std::vector<PredicateGroup_t> predicate_groups;
    std::vector<Action_t>         actions;
    G_TARGET                      target_selector{};
    uint16                        retry_delay;
    timer::time_point             last_used;
    std::string                   identifier;
    // XI: Forever Offline (Gambits 0.3.3, Bard role targeting): for a TANK / MELEE / CASTER / RANGED target, more roles
    // that also qualify (OR) and roles that never do (any of them excludes; exclusion wins). Bits: 1 tank, 2 melee,
    // 4 caster, 8 ranged. 0 / 0 = the target's own role only, as before. Set by AddGambit from the target argument's
    // high byte (squad Rule Sets: target | include << 8 | exclude << 12).
    uint8                         role_include{ 0 };
    uint8                         role_exclude{ 0 };
    // XI: Forever Offline (alliances, 2026-12-13): the rule's own settings, read by AddGambit from its marks (RULE_SCOPE ...).
    // All 0 / false = a rule as before. scope_wide and category are worked out from the action's data when the rule is added.
    uint8                     scope{ 0 };          // squad::alliance::Scope, as the rule asks
    bool                      scope_wide{ false }; // the action's data lets it reach past the member's own party
    uint32                    tactics_in{ 0 };
    uint32                    tactics_not{ 0 };
    bool                      in_turn{ false };
    bool                      free_two_hour{ false };
    bool                      damage_two_hour{ false }; // (2026-12-17: squad_alliance.h IsDamageTwoHour)
    squad::alliance::Category category{ squad::alliance::Category::Other };
    // XI: Forever Offline (2026-12-14, gear swaps for squads): the number of the gear set a squad mate's body wears for
    // this rule's action (modules/custom/v2/gearswap.lua gives the numbers; CGambitsContainer::SetGearSet). 0 = none.
    // While the rule's actions run the engine keeps it in the owner's local var GAMBIT_GEAR_SET, which the character host
    // hands to Lua right before the action (gambit_char_controller.cpp).
    uint16                        gear_set{ 0 };
    // XI: Forever Offline (2026-12-13, gambits_rule_note.h): what happened when the engine last looked at this rule, when it
    // last acted and on whom (RuleReports). Nothing in the engine reads them.
    note::Reason      note_reason{ note::Reason::NotLooked };
    uint8             note_group{ note::ClosestMiss::None };
    timer::time_point note_checked;
    timer::time_point note_used;
    std::string       note_target;

    void Note(const note::Reason reason, const timer::time_point when, const uint8 group = note::ClosestMiss::None)
    {
        note_reason  = reason;
        note_group   = group;
        note_checked = when;
    }

    void NoteUsed(const timer::time_point when, const std::string& targetName)
    {
        Note(note::Reason::Used, when);
        note_used   = when;
        note_target = targetName;
    }

    Gambit_t()
    : retry_delay(0)
    {
    }
};

// XI: Forever Offline (2026-12-13): the state of one rule, for the Gambits editor (CGambitsContainer::RuleReports)
struct RuleReport_t
{
    std::string           identifier;
    note::Reason          reason{ note::Reason::NotLooked };
    note::Detail          detail{ note::Detail::None };
    std::optional<uint8>  group;            // the condition group that does not hold (0 = the first)
    std::optional<uint32> checkedSeconds;   // since the engine looked at it
    std::optional<uint32> usedSeconds;      // since it acted
    uint32                waitSeconds{ 0 }; // of its own wait (retry) left
    std::string           target;           // whom it acted on
};

// TODO
struct Chain_t
{
    std::vector<Gambit_t> gambits;

    Chain_t() = default;
};

// TODO: smaller types, make less bad.
struct TrustSkill_t
{
    G_REACTION     skill_type{};
    uint32         skill_id;
    uint8          primary;
    uint8          secondary;
    uint8          tertiary;
    xi::TargetType valid_targets{};

    TrustSkill_t()
    : skill_id(0)
    , primary(0)
    , secondary(0)
    , tertiary(0)
    {
    }

    TrustSkill_t(G_REACTION _skill_type, uint32 _skill_id, uint8 _primary, uint8 _secondary, uint8 _tertiary, xi::TargetType _valid_targets)
    : skill_type(_skill_type)
    , skill_id(_skill_id)
    , primary(_primary)
    , secondary(_secondary)
    , tertiary(_tertiary)
    , valid_targets(_valid_targets)
    {
    }
};

class CGambitsContainer
{
public:
    CGambitsContainer(CTrustEntity* trust)
    : POwner(trust)
    , m_Host(MakeTrustHost(trust))
    {
    }

    // XI: Forever Offline (unified gambits): the same engine for another kind of owner (a character, gambits_host.h)
    CGambitsContainer(CBattleEntity* owner, std::unique_ptr<IGambitsHost> host)
    : POwner(owner)
    , m_Host(std::move(host))
    {
    }

    ~CGambitsContainer() = default;

    DISALLOW_COPY_AND_MOVE(CGambitsContainer);

    auto NewGambitIdentifier(const Gambit_t& gambit) const -> std::string;
    auto AddGambit(const Gambit_t& gambit) -> std::string;
    void RemoveGambit(const std::string& id);
    // XI: Forever Offline (2026-12-14, gear swaps): the gear set number of the rule with this identifier (Gambit_t::gear_set)
    auto SetGearSet(const std::string& id, uint16 gearSet) -> bool;
    void RemoveAllGambits();

    // the owner finished casting (CBattleEntity::OnCastFinished; not called for an interrupted cast): a rule's TIMER starts
    void CastFinished(xi::Spell spell);
    // the area spell a rule walked in for has started: its wait and TIMER count from now
    void SteppedCastStarted(timer::time_point tick);
    // XI: Forever Offline (2026-12-13): every rule's state now, in their order (the editor asks every few seconds)
    auto RuleReports() -> std::vector<RuleReport_t>;
    // XI: Forever Offline (alliances, 2026-12-13): could this member take a turn of that kind now (an "in turn" rule of the
    // kind that is in play and ready: its spell or ability, in reach of what the turn is about)? Asked by the other members.
    auto TurnReady(squad::alliance::Turn turn, const CBattleEntity* PEvent) -> bool;
    // supportOnly (XI: Forever Offline, B3b): out of combat, only the support rules (gambits_support.h)
    // wakeOnly (F18): resting in a fight, only the rules marked "Wake to act" (G_CONDITION::WAKE); one that acts stands the mate up for that action only
    auto Tick(timer::time_point tick, bool supportOnly = false, bool wakeOnly = false) -> Task<void>;

    // XI: Forever Offline (2026-12-26, Discord blitz: "sleepga add" in party chat): the adds a request may go on, nearest first, by the
    // same choice as the target ENEMY_ADD. What the player asks for does not wait out this caster's resists, and an add another
    // mate is busy with comes only when there is no other. PSpell: what is asked for, or nullptr (an ability, a weapon skill)
    auto AddsForRequest(CSpell* PSpell, float reach) -> std::vector<CBattleEntity*>;

    // XI: Forever Offline (unified gambits): the host's start of a tick (a character reads its spells and weapon skills again)
    void BeginHostTick()
    {
        m_Host->BeginTick(*this);
    }

    // XI: Forever Offline (2026-12-12): a tick in which the owner's rules wait (it works on what its player asked for)
    void HeldTick(const timer::time_point tick)
    {
        ResumeAttacksAfterSata(tick);
        ApplyHolds();
    }

    // XI: Forever Offline (unified gambits): the real player the owner answers to (a trust's master)
    auto Master() const -> CCharEntity*
    {
        return m_Host->Master();
    }
    // XI: Forever Offline (2026-12-09, Discord Jaymz): the owner's side is in a fight: the owner, the player, a party member
    // or one of the player's mates is engaged (OUT_OF_COMBAT / ALSO_OUT_OF_COMBAT read it; before, only owner and player)
    auto PartyFighting() const -> bool;
    // XI: Forever Offline (2026-12-10, Discord Jaymz "out of combat gambits fire in town"): the owner stands in a town (a zone
    // whose type has City: no fights there), so OUT_OF_COMBAT and ALSO_OUT_OF_COMBAT are false between fights
    auto InTown() const -> bool;
    // XI: Forever Offline (2026-12-09, Discord Jaymz): the target's skillchain effect is under 3 s old, so a squad mate's weapon
    // skill now would open anew instead of closing or continuing it (it waits)
    auto SkillchainTooFresh(const CBattleEntity* PTarget) const -> bool;
    // XI: Forever Offline (2026-12-03, Discord Kupo Nut): a mate resting in a fight is disengaged, so it has no battle target and a
    // "Wake to act" rule against the enemy (a nuke) never found one. The controller puts the fight's monster here for the wake pass.
    CBattleEntity* WakeTarget = nullptr;
    // XI: Forever Offline (2026-12-03): the player has not stood still long enough: "Out of combat" rules wait (set by the controller)
    bool MasterMoving = false;
    // XI: Forever Offline (2026-12-05, Discord Art-Machine: "check position, adjust" between actions): a squad mate that keeps a
    // distance (or a chosen position) is still walking to its spot in this fight; until it is there only the support rules
    // (cures, -na, Raise, status fixes) act. Set by the controller every combat tick.
    bool OutOfPlace = false;

    // XI: Forever Offline (Gambits-only plan, phase 2b): the rules hold a weapon skill row (G_REACTION::WS). Then the rules
    // decide when a weapon skill is used: the automatic one before the rules (tp_trigger) is not tried.
    auto HasWeaponSkillRules() const -> bool;
    // (2026-12-08, the owner: "Y having TP must not make X open") one of those rows closes: it asks for an open skillchain
    // (SC_AVAILABLE). Only such a member is a partner for another member's opening (PotentialCloserReady).
    auto HasClosingWeaponSkillRule() const -> bool;
    // (2026-12-08, audit P2) both answers are worked out once per rule list (they were a walk through the list at every
    // call, several times a rules pass and once per party member for "a partner is ready"): bit 0 a weapon skill row,
    // bit 1 one that closes; -1 = not worked out since the list last changed (AddGambit, RemoveGambit, RemoveAllGambits)
    auto WsRuleFlags() const -> int8;
    mutable int8 m_wsRuleFlags{ -1 };
    // XI: Forever Offline (owner, 2026-12-07: weapon skills only by rules) true when this member's weapon skills come only from
    // its rules: it has weapon skill rows, or its Rule Set was applied as "rules only" (local var SQUAD_WS_BYRULES, squad.lua)
    auto WeaponSkillsByRules() const -> bool;

    // TODO: make private
    std::vector<TrustSkill_t> tp_skills;
    // XI: Forever Offline (2026-12-24) every weapon skill a squad mate, a bot or the player's own character can use
    // now. tp_skills is what "Best" chooses among (cut down to the preferred list); a rule that names one looks here too
    // (NamedWeaponSkill). Empty for any other Trust.
    std::vector<TrustSkill_t> usable_skills;
    G_TP_TRIGGER              tp_trigger{};
    G_SELECT                  tp_select{};
    uint16                    tp_value{};

private:
    // XI: Forever Offline (alliances, 2026-12-13, squad_alliance.h): the member's alliance settings, read once a pass
    struct AllyState
    {
        uint32 party{ 0 };
        uint32 gates{ 0 };    // (with what an attack order lifts: squad_alliance.h LiftedGates)
        uint32 addGates{ 0 }; // ... as they stand, for its rules on an add
        uint32 tank{ 0 };
        uint32 support{ 0 };
        uint32 burst{ 0 };
        uint32 kill{ 0 };
        uint32 sleep{ 0 };
        uint32 tactics{ 0 };
    };

    auto ReadAlly() const -> AllyState;
    auto HoldGates() const -> uint32; // (the gates that count against the monster it fights)
    // the party walks: the owner's own party (a trust's: its master's, as before), its whole alliance, the members a rule's
    // scope means now, and the number (1-3) of a party of the alliance
    void ForOwnParty(const std::function<void(CBattleEntity*)>& fn) const;
    void ForOwnAlliance(const std::function<void(CBattleEntity*)>& fn) const;
    auto PartyNumber(const CParty* PParty) const -> uint32;
    auto ServedFirst(const Gambit_t& gambit, const AllyState& ally, const CBattleEntity* PMember) const -> bool; // ("support ptN")
    auto ScopeMembers(const Gambit_t& gambit, const AllyState& ally) const -> std::vector<CBattleEntity*>;
    auto Foes(const position_t& anchor, float radius) const -> std::vector<CBattleEntity*>; // the monsters fighting the owner's side
    // the built-in gates and safeties
    void ApplyHolds();                                              // normal attacks under "hold melee" / kiting
    auto KillTarget(const AllyState& ally) const -> CBattleEntity*; // the kill order's first, when it can be fought now
    auto GuardedAsleep(const CBattleEntity* PMob, const AllyState& ally) const -> bool;
    auto SleeperInArea(const position_t& center, float radius, const CBattleEntity* PKill, const AllyState& ally) const -> bool;
    auto HealComing(CSpell* PSpell, CBattleEntity* target) const -> bool; // (alliances) a Cure / the same -na already coming for that member
    auto WeaponSkillHeld(const CWeaponSkill* PWeaponSkill, CBattleEntity* target) -> bool;
    auto CanReachMember(const CSpell* PSpell, const CBattleEntity* target) const -> bool;
    auto SpellBlocked(const Gambit_t& gambit, CSpell* PSpell, CBattleEntity* target, const AllyState& ally) -> std::optional<note::Reason>;
    auto AreaSleepBlocked(CSpell* PSpell, const CBattleEntity* target, const AllyState& ally) const -> bool; // an area sleep on an add
    auto KeepAsleepAdd(float reach, const AllyState& ally) -> std::vector<CBattleEntity*>;                   // "keep asleep <t>": that add, or none
    auto MainTankPlace() const -> uint32; // the lowest ALLY_TANK alive in the alliance, 0 = none
    // whom the target MAIN_TANK means, and those members in the whole alliance (the condition HATE_LT_TANK)
    auto IsMainTank(const CBattleEntity* PMember, uint32 mainPlace, uint32 activeTank) const -> bool;
    auto ActingMainTanks(const CBattleEntity* PEnemy) const -> std::vector<const CBattleEntity*>;
    auto ActiveTank(const CBattleEntity* PEnemy) const -> uint32; // (2026-12-17) told by Lua for this enemy: the player himself, or who took it from him; 0 = the order
    auto HateLeftToTank(const AllyState& ally) const -> bool; // the owner's hate rows wait for a tank that stands
    // taking turns
    auto              TurnOf(const Gambit_t& gambit) const -> squad::alliance::Turn;
    auto              MyTurn(const Gambit_t& gambit, CBattleEntity* target, timer::time_point tick) -> bool;
    void              ClaimTurn(const Gambit_t& gambit, CBattleEntity* target);
    // (the event another member was left the turn for, and since when: one for each kind of turn, squad::alliance::Turn)
    std::array<uint32, 6>            m_turnWaitFor{};
    std::array<timer::time_point, 6> m_turnWaitSince{};
    void AfterSleepOnAdd(const Gambit_t& gambit, CBattleEntity* PAdd, int64_t now); // a sleep row cast on an add: marks, the report
    auto SomebodyFights(const CBattleEntity* PMob, bool othersOnly = false) const -> bool; // a member of the alliance is on this monster now
    bool m_holdPaused{ false }; // (the normal attacks are off for a hold; what they were before)
    bool m_holdPausedWas{ true };

    // (review E4) the pet the hold stopped and what its own setting was; the hold ends: the owner's and that pet's normal
    // attacks as they were
    squad::alliance::PetHold m_holdPet{};
    void                     ReleaseHolds(bool rulesGone);
    // (review E2 / E3, TurnReady) the row's target can be the event, and its action reaches it
    auto RowCanTake(const Gambit_t& gambit, const CBattleEntity* PEvent, const AllyState& ally) -> bool;

    auto NoteDetail(const Gambit_t& gambit) -> note::Detail; // XI: Forever Offline: why its action cannot start (RuleReports)
    auto InRole(const CBattleEntity* PMember, uint8 bit) const -> bool; // XI: Forever Offline: role bit 1 tank, 2 melee, 4 caster, 8 ranged
    // (dryRun, alliances review E1: another member asks whether the owner's rule would fire, TurnReady) the same answer without
    // touching the owner: a TIMER window is read, not used up; the bar element is not noted; RANDOM counts as "may fire"
    auto CheckTrigger(const CBattleEntity* triggerTarget, const Gambit_t& gambit, size_t predicateGroupIndex, PredicateGroup_t& predicateGroup, bool dryRun = false) -> bool;
    auto TryTrustSkill(bool dryRun = false) -> bool;                            // (dryRun: XI: Forever Offline, gambits_sata.h)
    auto TrySettingsTrustSkill(CBattleEntity* target, bool dryRun = false) -> bool; // the OPEN_AT_TP .. AT_TP triggers
    // XI: Forever Offline (Gambits-only plan, phase 2b): a weapon skill as a Rule Set row (G_REACTION::WS)
    auto TryRuleWeaponSkill(const Action_t& action, bool dryRun = false, bool ignoreHold = false) -> bool;
    auto RequestRuleAmmo(uint32 itemId) -> bool; // (Squadmates V2) the ammunition a ranged attack rule names is on (0 = the usual one)
    // XI: Forever Offline (owner, 2026-12-07: a squad Thief's Sneak / Trick Attack with a rule weapon skill) the squad SA/TA
    // pairing (gambits_sata.h) for a member whose weapon skills come by rules:
    //   GambitConditionsHold  the conditions of one rule hold now for its own target (Self, or the member's enemy)
    //   RuleWeaponSkillNow    the first weapon skill rule, in order, whose wait is over and whose conditions hold: would it
    //                         go now (fire = false), or use it (fire = true; the rule's wait starts)
    //   AbilityRuleHolds      a rule that uses this job ability has its conditions met now
    auto GambitConditionsHold(Gambit_t& gambit) -> bool;
    // XI: Forever Offline (2026-12-08, "Refresh early"): how long before a buff runs out a rule marked REFRESH_EARLY may renew
    // it - the cast time of the rule's spell (the one it names, or the best of its family now) + 2 s; nothing for a rule
    // without the mark
    auto RefreshEarlyWindow(const Gambit_t& gambit) -> std::optional<timer::duration>;
    auto RuleWeaponSkillNow(bool fire) -> bool;
    auto AbilityRuleHolds(uint16 abilityId) -> bool;
    auto TpRuleReady(timer::time_point tick) -> bool;                           // XI: Forever Offline (2026-12-04, squad_tp_rule.h)
    auto WeaponSkillWouldFire() -> bool;                                        // XI: Forever Offline: squad SA/TA pairing
    auto CloserOpening(const CBattleEntity* target) -> std::optional<std::pair<int64, int64>>; // (option B) ms since, duration
    auto RuleCloses(const std::list<xi::SkillchainType>& resonance, bool windowOpen) -> bool;  // (2026-12-14) by the rules
    auto SataClosePassDue(bool busy) -> bool;                                                  // (2026-12-14)
    auto PotentialCloserReady(const CBattleEntity* target, uint32 opener) const -> bool;       // opener: the weapon skill a rule names, 0 = the opening pick
    auto ClosesWith(const std::list<xi::SkillchainType>& resonance, const CBattleEntity* target, uint32 only) const -> bool; // only: 0 = any
    auto InWeaponSkillRange(const CWeaponSkill* PWeaponSkill, const CBattleEntity* target) const -> bool;
    auto ReachesWithWeaponSkill(const CBattleEntity* target, uint32 only = 0) const -> bool; // only: 0 = any
    auto NamedWeaponSkill(uint32 id) const -> Maybe<TrustSkill_t>; // the one a rule names, on the preferred list or not
    // (2026-12-05, Discord Jaymz; the owner: option 1) false for an area weapon skill: never chosen by itself (one picked by
    // the player, the only one in the list, is always allowed); (2026-12-06, Discord Rysan) out of melee reach, also false for
    // a melee weapon's weapon skill when the list has ranged ones (bow, gun, throwing)
    auto AreaWeaponSkillOk(const TrustSkill_t& skill, const CBattleEntity* target) const -> bool;
    auto OpeningWeaponSkill(const CBattleEntity* target) const -> Maybe<TrustSkill_t>; // the last allowed one, or none
    auto PartyHasHealer() -> bool;
    // XI: Forever Offline (2026-12-26)
    auto CombatEnemy() const -> CBattleEntity*; // the monster it fights, in the wake pass the fight's
    timer::time_point m_areaBuffLeftAt{};       // since when Protectra / Shellra are left to a mate with a higher tier
    std::string       m_steppedRule;            // the rule whose area spell the owner walks in for
    // XI: Forever Offline (2026-12-03): another squad mate of the party, alive and near, knows a higher Protectra / Shellra than spellId
    auto HigherAreaBuffElsewhere(xi::Spell spellId) const -> bool;
    auto LeaveAreaBuff(xi::Spell spellId, timer::time_point tick) -> bool; // ... and it is given the time to cast it
    // XI: Forever Offline (2026-12-03): no camp, or PEntity is inside the camp's fight reach (IN_CAMP, the add targets)
    auto InCampOrRoaming(const CBattleEntity* PEntity) const -> bool;
    auto PartyHasTank() -> bool;
    auto BestBurstSpell(CBattleEntity* target, uint32 maxTier = 0) -> Maybe<xi::Spell>; // XI: Forever Offline (job expansion): MB_ELEMENT; (F10) tier cap
    auto BestAoeAgainstWeakness(CBattleEntity* target) -> Maybe<xi::Spell>;             // XI: Forever Offline (2026-11-29): G_SELECT::BEST_AOE_WEAKNESS
    // XI: Forever Offline (F21, 2026-11-27): the add for an ENEMY_ADD rule (squad_add_target.h), or nullptr
    auto                                     PickFallen(const CSpell* PSpell, const std::vector<CBattleEntity*>& members) -> std::vector<CBattleEntity*>; // (2026-12-13) the fallen members this spell can go on now
    auto                                     PickAdds(float reach, bool allowAsleep, bool ignoreHolds, bool sleepOnly, bool ignoreTries = false) -> std::vector<CBattleEntity*>; // eligible adds, nearest first
    HashMap<uint32, squad::addtarget::Tries> m_AddTries;        // (F21) this caster's tries per add (the resist backoff)
    auto EstimatedCastTime(CSpell* PSpell) const -> timer::duration;
    // XI: Forever Offline (2026-12-09, Discord blitz): "Cure to fit" and "Remove ailment". Asks Lua (xi.squad.smartSpell,
    // squad_smart.lua) for the candidates in order and returns the first one this member can cast now, or nothing
    auto SquadPickSpell(CBattleEntity* target, uint32 arg) -> Maybe<xi::Spell>;
    bool              m_pickNoDamage = false;     // (2026-12-26) a hold call or kiting stops damage: "Weaken enemy" leaves out Dia, Bio and Poison
    bool              m_pickLeavesAreaBuff = false; // "Keep buffs up" out of combat leaves Protectra / Shellra to a mate with a higher tier
    timer::time_point m_pickTick{};
    auto HoldWeaponSkill(CBattleEntity* target) -> bool; // XI: Forever Offline (job expansion): squad SA/TA before a WS
    // XI: Forever Offline (2026-11-23, final batch, gambits_sata.h)
    auto SataOpeningStart(const CBattleEntity* target) const -> std::optional<timer::time_point>; // a tier-0 opening's start
    auto TryUseSataWhenReady(timer::time_point tick, bool busy) -> bool;                       // I-B
    auto SataAbilityEndsThisTick(timer::time_point tick) const -> bool;                        // I-C
    auto SataStackDue() const -> bool; // (2026-12-14) the second of Sneak / Trick Attack may go now (sata::StackDue)
    void WithdrawSataAfterWeaponSkill(const CBattleEntity* target);                            // R
    // (2026-12-08) Sneak Attack + Trick Attack together, and no swing between a paired ability and its weapon skill
    auto TryStackSata(timer::time_point tick) -> bool;
    void PauseAttacksForSata(timer::time_point tick);
    void ResumeAttacksAfterSata(timer::time_point tick);
    // XI: Forever Offline (2026-11-30, squad_reaction.h): the mate's target is casting / readying a move / using an ability
    // and the mate has a rule that reacts to that: run the rules on this tick (every tick until the mate acts), not at the
    // next 2-3 s pass. busy: the mate is in an action state now
    auto ReactionPassDue(bool busy) -> bool;

    // XI: Forever Offline (unified gambits): the owner's spells (a trust's mob spell list, a character's learned spells)
    auto Spells() const -> CMobSpellContainer*
    {
        return m_Host->Spells();
    }

    CBattleEntity*                POwner;
    std::unique_ptr<IGambitsHost> m_Host; // XI: Forever Offline (unified gambits): who the owner answers to, its spells, its actions
    timer::time_point             m_lastAction;
    std::vector<Gambit_t> gambits;
    uintptr_t             m_reactionKey{ 0 }; // (the enemy action an early pass was already run for)

    // XI: Forever Offline (2026-11-23, gambits_sata.h): a paired Sneak/Trick Attack was used; until m_sataFollowUpUntil the
    // weapon skill is tried on every tick
    bool              m_sataFollowUp{ false };
    timer::time_point m_sataFollowUpUntil{};
    // (option B) the opening (its start) for which an open window was already held one pass: never held twice
    timer::time_point m_sataHeldOpening{};
    // (2026-12-14) weapon skills by rules: the opening that had its pass at once, and the next pass while the close waits
    timer::time_point m_sataPassOpening{};
    timer::time_point m_sataHeldPassAt{};
    // (final batch) the request the rule's gate made: its ability, the opening (start) it was made for, and whether it was the
    // first action-taking rule of that pass (no earlier rule acted). I-B completes only such a request, for that opening.
    uint16            m_sataReqAbility{ 0 };
    timer::time_point m_sataReqOpening{};
    bool              m_sataReqClean{ false };
    // (final batch, I-C) the paired ability that was used and when (taken right after the use: at or after the state's entry)
    uint16            m_sataUsedAbility{ 0 };
    timer::time_point m_sataUsedAt{};
    // (2026-12-08) the other of the two was tried for this weapon skill; the normal attacks are paused (what they were
    // before, and the latest moment they come back)
    bool              m_sataStackTried{ false };
    bool              m_sataAwaitWs{ false }; // (2026-12-21) its weapon skill was asked for and has not been seen starting yet
    bool              m_sataPaused{ false };
    bool              m_sataPausedWas{ true };
    timer::time_point m_sataPauseUntil{};

    void                                    StartTimer(const Gambit_t& gambit, const CBattleEntity* PSubject);
    HashMap<std::string, timer::time_point> m_timerConditionLastTrigger; // when each rule with a TIMER last acted, by member
    Maybe<std::pair<xi::Spell, std::string>> m_timerOfCast;               // the spell a rule with a TIMER is casting now, and its key above

    // XI: Forever Offline: area rules that keep acting on a member they do not reach rest for a while (gambits_backoff.h)
    backoff::Guard m_AreaGuard;

    std::set<xi::Job> melee_jobs = {
        xi::Job::WAR,
        xi::Job::MNK,
        xi::Job::THF,
        xi::Job::PLD,
        xi::Job::DRK,
        xi::Job::BST,
        xi::Job::SAM,
        xi::Job::NIN,
        xi::Job::DRG,
        xi::Job::BLU,
        xi::Job::PUP,
        xi::Job::DNC,
        xi::Job::RUN,
    };

    std::set<xi::Job> caster_jobs = {
        xi::Job::WHM,
        xi::Job::BLM,
        xi::Job::RDM,
        xi::Job::BRD,
        xi::Job::SMN,
        xi::Job::BLU,
        xi::Job::SCH,
        xi::Job::GEO,
        xi::Job::RUN,
    };
};

} // namespace gambits
