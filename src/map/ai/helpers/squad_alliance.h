/*
===========================================================================

  Copyright (c) 2026 LandSandBoat Dev Teams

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

#include <array>
#include <cstdint>
#include <optional>

#include "squad_enemy_name.h"

// XI: Forever Offline (alliances, 2026-12-13): what the gambit engine reads of the alliance, and the rules it applies with it.
// The alliance state lives in Lua (modules/custom/lua/alliance.lua); it reaches the engine as local vars on each member, all 0
// for a member outside every alliance and call. A rule without a scope, a tactics gate or a flag, on a member whose vars
// are all 0, runs exactly as before. Free of engine types, so the rules can be read and tested on their own.
namespace squad::alliance
{

// the member's local vars (0 = unused)
inline constexpr const char* VarParty   = "ALLY_PARTY";   // 1-3, its party in the game alliance: 1 = the party of the player who formed it, the same numbers for everyone
inline constexpr const char* VarGates   = "ALLY_GATES";   // Gate bits: the hold calls and kiting
inline constexpr const char* VarLift    = "ALLY_LIFT";    // the id of the monster an attack order lifts its holds for (LiftedGates)
inline constexpr const char* VarTank    = "ALLY_TANK";    // 1 = main tank, 2 and up = off tanks in turn order
// (2026-12-17) on the player: who is the active tank of the monster he fights, when that is not told by the order above: himself with
// the role Tank, or the member that took it from him. Written by modules/custom/lua/alliance_stand.lua alone (ActiveTankOf)
inline constexpr const char* VarActiveMob  = "ALLY_TANK_MOB"; // the id of that monster, 0 = the order tells it
inline constexpr const char* VarActiveTank = "ALLY_TANK_ID";  // the id of that tank
inline constexpr const char* VarSupport = "ALLY_SUPPORT"; // the party its default-scope rules serve first
inline constexpr const char* VarBurst   = "ALLY_MB";      // the only element it may magic burst with
inline constexpr const char* VarKill    = "ALLY_KILL";    // the id of the kill target
// (2026-12-14) the sleep duty is the built-in tactic sleepadds (alliance.lua): the Stock sets' sleep rows are gated on it. This
// var only tells the engine that the duty is on (1: sleep safety guards every sleeping monster) or which one monster a "keep
// asleep <t>" names (its id: the only target of the member's sleep rows on adds, KeepAsleepId). It never casts anything.
inline constexpr const char* VarSleep   = "ALLY_SLEEP";
inline constexpr const char* VarTactics = "ALLY_TACTICS"; // the tactics that are on, as bits of its own Rule Set's names

enum Gate : uint32_t
{
    HoldMelee   = 1,
    HoldMagic   = 2,
    HoldTwoHour = 4,
    Kiting      = 8,
};

// the scope of a party target: whom "Party", "Tank", "Fallen party member" ... may mean
enum class Scope : uint8_t
{
    Own      = 0, // the member's own party (every rule before alliances)
    Party1   = 1,
    Party2   = 2,
    Party3   = 3,
    Alliance = 4,
};

constexpr auto ScopeOf(const uint32_t arg) -> Scope
{
    if (arg >= 1 && arg <= 4)
    {
        return static_cast<Scope>(arg);
    }

    return Scope::Own; // (a value this engine does not know: the rule stays in its own party)
}

// what kind of row a rule is, from its action alone (nothing for the player to tag)
enum class Category : uint8_t
{
    Other   = 0, // healing, support, control, a pet called or healed ...: no hold stops it
    Melee   = 1, // weapon skills of a melee weapon, a pet sent to fight (and the normal attacks, which are not a row)
    Magic   = 2, // offensive spells, Blood Pacts: Rage, ranged attacks and the weapon skills of a ranged weapon
    Hate    = 3, // Provoke, Flash, Shield Bash, Animated Flourish ...: kept under every hold
    TwoHour = 4, // a job's one-hour ability
};

constexpr auto IsDamage(const Category category) -> bool
{
    return category == Category::Melee || category == Category::Magic;
}

// a hold call stops this row. A kiting member keeps its hate rows and its support, and nothing that deals damage.
// (2026-12-17, the owner: "hold all" is all damage) damagingTwoHour: a two-hour that deals damage or makes the member deal more (Hundred
// Fists, Manafont ...) also waits while melee and magic are both held, or while it kites, whatever its tick "fires on its own" says
constexpr auto Held(const Category category, const uint32_t gates, const bool freeTwoHour, const bool damagingTwoHour = false) -> bool
{
    switch (category)
    {
        case Category::Melee:
            return (gates & (Gate::HoldMelee | Gate::Kiting)) != 0;
        case Category::Magic:
            return (gates & (Gate::HoldMagic | Gate::Kiting)) != 0;
        case Category::TwoHour:
            return ((gates & Gate::HoldTwoHour) != 0 && !freeTwoHour) ||
                   (damagingTwoHour && ((gates & (Gate::HoldMelee | Gate::HoldMagic)) == (Gate::HoldMelee | Gate::HoldMagic) || (gates & Gate::Kiting) != 0));
        default:
            return false;
    }
}

// (2026-12-17, the owner) an attack order lifts "hold melee" and "hold magic" for the monster it names, while the member fights
// that one: the gates that count. Not for its rules on an add, not the two-hours, not kiting
constexpr auto LiftedGates(const uint32_t gates, const uint32_t lift, const uint32_t fights) -> uint32_t
{
    return lift != 0 && lift == fights ? gates & ~static_cast<uint32_t>(Gate::HoldMelee | Gate::HoldMagic) : gates;
}

// the two-hours that are damage (job ability ids): Mighty Strikes, Hundred Fists, Manafont, Chainspell, Blood Weapon, Eagle Eye Shot,
// Meikyo Shisui, Mijin Gakure, Spirit Surge, Astral Flow, Azure Lore, Overdrive. Not the ones that protect or help
inline constexpr std::array<uint16_t, 12> DamageTwoHours = { 16, 17, 19, 20, 23, 26, 27, 28, 29, 30, 93, 135 };

constexpr auto IsDamageTwoHour(const uint32_t ability) -> bool
{
    for (const auto id : DamageTwoHours)
    {
        if (id == ability)
        {
            return true;
        }
    }

    return false;
}

// the tactics gate of a rule: in play while any of its "in" tactics is on (none listed: always) and none of its "not" ones
constexpr auto InPlay(const uint32_t in, const uint32_t notIn, const uint32_t on) -> bool
{
    return (in == 0 || (in & on) != 0) && (notIn & on) == 0;
}

// taking turns: which list decides the order of a rule marked "in turn"
enum class Turn : uint8_t
{
    None    = 0,
    Stun    = 1,
    Sleep   = 2,
    Raise   = 3,
    TwoHour = 4,
    Tank    = 5,
};

inline constexpr std::array<const char*, 6> TurnVar = { "", "ALLY_TURN_STUN", "ALLY_TURN_SLEEP", "ALLY_TURN_RAISE", "ALLY_TURN_2HR", "ALLY_TANK" };
// on what the turn is about (a monster, a fallen member, the player for a rule on oneself): who took it, and until when
inline constexpr std::array<const char*, 6> ClaimBy    = { "", "ALLY_TURN_BY_1", "ALLY_TURN_BY_2", "ALLY_TURN_BY_3", "ALLY_TURN_BY_4", "ALLY_TURN_BY_5" };
inline constexpr std::array<const char*, 6> ClaimUntil = { "", "ALLY_TURN_UNTIL_1", "ALLY_TURN_UNTIL_2", "ALLY_TURN_UNTIL_3", "ALLY_TURN_UNTIL_4", "ALLY_TURN_UNTIL_5" };

// how long one member's turn keeps the others off the same event (seconds): a Stun's cast and its effect, a Sleep landing,
// a Raise's cast, one two-hour's effect before the next member's, a Provoke's recast
constexpr auto ClaimSeconds(const Turn turn) -> uint32_t
{
    switch (turn)
    {
        case Turn::Stun:
            return 4;
        case Turn::Sleep:
            return 8;
        case Turn::Raise:
            return 12;
        case Turn::TwoHour:
            return 30;
        case Turn::Tank:
            return 5;
        default:
            return 0;
    }
}

// A member that left the turn to one before it in the order goes itself when that one has not taken it after this long
// (milliseconds; its own rule did not fire: its conditions, its place). 0 = it never does: an off tank does not take hate
// because the main tank waits for its Provoke.
constexpr auto PatienceMs(const Turn turn) -> int64_t
{
    switch (turn)
    {
        case Turn::Stun:
            return 1200;
        case Turn::Sleep:
            return 3000;
        case Turn::Raise:
            return 6000;
        case Turn::TwoHour:
            return 5000;
        default:
            return 0;
    }
}

// the wait above belongs to one event: left alone this much longer than the patience, it starts anew
inline constexpr int64_t PatienceSlackMs = 4000;

// a goes before b: a place in the role's list first (1, 2, 3 ...), members that are not on it after those, by their id
constexpr auto GoesBefore(const uint32_t placeA, const uint32_t idA, const uint32_t placeB, const uint32_t idB) -> bool
{
    if ((placeA != 0) != (placeB != 0))
    {
        return placeA != 0;
    }

    if (placeA != placeB)
    {
        return placeA < placeB;
    }

    return idA < idB;
}

// "the enemy has one of these effects": up to three effect ids in one argument, 10 bits each (0 = none)
inline constexpr uint32_t EffectBits  = 10;
inline constexpr uint32_t EffectMask  = 0x3FF;
inline constexpr uint32_t EffectSlots = 3;

constexpr auto EffectAt(const uint32_t arg, const uint32_t slot) -> uint32_t
{
    return (arg >> (slot * EffectBits)) & EffectMask;
}

// Sleep safety. A sleeping monster is "guarded" when the member is in an alliance, has a kill order or the sleep duty, or the
// monster was put to sleep under the sleep duty (the mark VarSlept on it); for a player who uses none of these, nothing changes.
// The kill target is the first of the kill order; with no kill order, the monster the member itself fights.
//  - a damage rule never goes on a guarded sleeping monster that is not the kill target;
//  - damage over time goes only on the kill target while a guarded monster sleeps near it;
//  - an area action is skipped while its area would reach a guarded sleeping monster that is not the kill target.
inline constexpr const char* VarSlept = "ALLY_SLEPT"; // on the monster: the id of the member that put it to sleep on duty

constexpr auto DamageTargetOk(const bool guardedAsleep, const bool isKillTarget) -> bool
{
    return !guardedAsleep || isKillTarget;
}

constexpr auto DotTargetOk(const bool guardedAsleep, const bool isKillTarget, const bool guardedSleeperNear) -> bool
{
    return isKillTarget || (!guardedAsleep && !guardedSleeperNear);
}

// (2026-12-14, the Stock sleep rows) an area sleep on an add is skipped while its area would also reach the kill target, the
// monster the member (or its player) fights, or any monster somebody of the alliance fights: it would put the fight to sleep
constexpr auto AreaSleepOk(const bool reachesKillTarget, const bool reachesFought, const bool reachesOthersFight) -> bool
{
    return !reachesKillTarget && !reachesFought && !reachesOthersFight;
}

// (fix 5, review 3-A #2) a member below this HP % is never passed over because another member's Cure is coming for it
inline constexpr uint8_t CureComingFloor = 35;

// Who the main tank is, for the target MAIN_TANK and the condition HATE_LT_TANK (gambits_container.cpp MainTankPlace, IsMainTank).
// MainPlaceWith: the main tank's place so far and one more member's place in the tanks role (ALLY_TANK, 0 = none); a member that
// does not stand (dead, weakened after a Raise, in another area) is passed over, so the next tank takes over by itself.
constexpr auto MainPlaceWith(const uint32_t lowest, const uint32_t place, const bool stands) -> uint32_t
{
    if (!stands || place == 0 || (lowest != 0 && place >= lowest))
    {
        return lowest;
    }

    return place;
}

// with a tanks role standing (mainPlace != 0) the member at that place; with none, a member with the party role Tank
constexpr auto MeansMainTank(const uint32_t mainPlace, const uint32_t place, const bool roleTank) -> bool
{
    if (mainPlace == 0)
    {
        return roleTank;
    }

    return place == mainPlace;
}

// (2026-12-17, the owner: the player may tank himself) the active tank of this enemy as a player's two vars say it, 0 = they say nothing
// about it and the order counts. enemy 0: the member fights nothing now, so the player's monster is meant
constexpr auto ActiveTankOf(const uint32_t enemy, const uint32_t activeMob, const uint32_t activeTank) -> uint32_t
{
    if (activeMob == 0 || (enemy != 0 && enemy != activeMob))
    {
        return 0;
    }

    return activeTank;
}

// is this character the main tank, with an active tank told (ActiveTankOf) or by the order?
constexpr auto IsTheMainTank(const uint32_t activeTank, const uint32_t id, const uint32_t mainPlace, const uint32_t place, const bool roleTank) -> bool
{
    if (activeTank != 0)
    {
        return id == activeTank;
    }

    return MeansMainTank(mainPlace, place, roleTank);
}

// ... or one of the other tanks: every member of the tanks order but the main tank, also one before it that is weakened after a Raise
constexpr auto IsOffTank(const uint32_t activeTank, const uint32_t id, const uint32_t mainPlace, const uint32_t place) -> bool
{
    if (place == 0)
    {
        return false;
    }

    if (activeTank != 0)
    {
        return id != activeTank;
    }

    return mainPlace != 0 && place != mainPlace;
}

// (2026-12-14, the owner: "only nuke when under 80% of the tank's enmity", the player decides) the condition HATE_LT_TANK, "my
// hate below N% of the tank's". Enmity as HATE_LT reads it: cumulative + volatile of active entries, in whole percent
// (enemyname::HatePercent, at most 100). The engine does not think for the player:
//  - the member is (one of) the tank(s) the target MAIN_TANK means: true (its own hate rows are not held back);
//  - no tank stands (none named, or every one dead, weakened or away): against the highest hate on the monster, exactly HATE_LT;
//  - the tank has no enmity on this monster (not on its list yet, or a monster the tank does not fight): false, the rule waits
//    (the player adds his own timing or an "or" with other conditions);
//  - else: the member's hate in percent of the tank's is below N. With several tanks (a plain party with more than one Tank
//    role), the one with the most enmity on the monster.
constexpr auto HateBelowTank(const bool selfIsTank, const bool tankStands, const int64_t mine, const int64_t tank, const int64_t highest, const int32_t limit) -> bool
{
    if (selfIsTank)
    {
        return true;
    }

    if (!tankStands)
    {
        return enemyname::HatePercent(mine, highest) < limit;
    }

    if (tank <= 0)
    {
        return false;
    }

    return enemyname::HatePercent(mine, tank) < limit;
}

// the condition NOT_FOUGHT: nobody of the alliance is on that monster, and it is not the kill target
constexpr auto NotFought(const bool somebodyFights, const bool isKillTarget) -> bool
{
    return !somebodyFights && !isKillTarget;
}

// "keep asleep <t>": the monster id in ALLY_SLEEP (0 and 1 name none: 1 is the duty for every add)
constexpr auto KeepAsleepId(const uint32_t sleepVar) -> uint32_t
{
    if (sleepVar > 1)
    {
        return sleepVar;
    }

    return 0;
}

// the condition READYING_MS_AOE: a TP move that hits an area, by its aoe value in the mob skill data (1 around the monster,
// 2 around its target, 3 an area too; 4 and 8 a cone). 0 is one target.
constexpr auto IsAreaMove(const uint8_t aoe) -> bool
{
    return (aoe > 0 && aoe < 4) || aoe == 4 || aoe == 8;
}

// the kind of a sleep: dark (Sleep, Sleepga) or light (Repose, the Lullabies). (2026-12-17, the owner) Sleep rows keep trying, also
// after resists: they leave a monster alone only when the game says it is immune to that kind (its immunity flag, what makes a
// cast answer "completely resists"). No count of failed casts, no pause of three minutes any more
enum class SleepKind : uint8_t
{
    Dark,
    Light,
};

// (review E1) the TIMER condition's window, kept per rule in `seen` (its key -> when it last opened). A real evaluation opens it
// (the first time, or once the interval has passed) and starts it anew. A dry run (another member asks whether this one would
// fire, TurnReady) gives the same answer and leaves the window as it was: before, the asking member used it up.
template <typename Map, typename Key, typename TimePoint, typename Duration>
auto TimerWindow(Map& seen, const Key& key, const TimePoint now, const Duration interval, const bool dryRun) -> bool
{
    const auto found = seen.find(key);
    if (found == seen.end())
    {
        if (!dryRun)
        {
            seen.emplace(key, now);
        }

        return true;
    }

    if (now - found->second < interval)
    {
        return false;
    }

    if (!dryRun)
    {
        found->second = now;
    }

    return true;
}

// (review E2 / E3) An earlier member holds a turn only when one of its "in turn" rows could act on what the turn is about. Whom
// a row can act on, by its target:
enum class Aim : uint8_t
{
    Self,    // itself: its own action in the fight (a two-hour, a hate row on itself): about a monster only the one it fights
    Enemy,   // the monster it fights
    Add,     // a monster other than the one it fights
    Player,  // the player it answers to
    Members, // a member inside the row's reach (its scope: own party, party 1-3, the alliance)
};

constexpr auto AimTakes(const Aim aim, const bool eventIsMonster, const bool eventIsItsEnemy, const bool eventIsPlayer, const bool eventInReach) -> bool
{
    switch (aim)
    {
        case Aim::Self:
            return !eventIsMonster || eventIsItsEnemy;
        case Aim::Enemy:
            return eventIsItsEnemy;
        case Aim::Add:
            return eventIsMonster && !eventIsItsEnemy;
        case Aim::Player:
            return eventIsPlayer;
        case Aim::Members:
            return eventInReach;
    }

    return false;
}

// Does a turn of this kind depend on what the row is aimed at? Not the two-hour order: there the asking member passes its
// own target (itself for a row on itself), so an earlier member's row on its enemy or on its own party would never match
// and two two-hours went at once (code review 2026-12-15). Stun, sleep, raise and tank turns are about one monster or one
// fallen member, and do.
constexpr auto TurnAsksAim(const Turn turn) -> bool
{
    return turn != Turn::TwoHour;
}

// ... and its action reaches the event from where the member stands (range 0: nothing to check, e.g. an action on oneself)
constexpr auto InActionRange(const float range, const float dist, const float hitboxes) -> bool
{
    return range <= 0.0f || dist <= range + hitboxes;
}

// (review E4) A hold (hold melee, kiting) stops a pet's normal attacks too. The pet's own setting is kept for the pet the hold
// met (a pet called during the hold: its setting when the hold met it), and only that pet gets it back when the hold ends.
struct PetHold
{
    uint32_t id  = 0; // the pet whose setting is kept (0 = none)
    bool     was = true;
};

constexpr auto HoldPet(const PetHold kept, const uint32_t petId, const bool attacksNow) -> PetHold
{
    if (kept.id == petId)
    {
        return kept;
    }

    return PetHold{ petId, attacksNow };
}

// the setting the pet out when the hold ends gets back (none for another pet, or with no pet out)
constexpr auto PetBack(const PetHold kept, const uint32_t petIdNow) -> std::optional<bool>
{
    if (kept.id == 0 || kept.id != petIdNow)
    {
        return std::nullopt;
    }

    return kept.was;
}

} // namespace squad::alliance
