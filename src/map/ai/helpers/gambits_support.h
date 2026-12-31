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

#include <cstdint>

#include "squad_cond_subject.h"

// XI: Forever Offline: which Gambits rules a squad mate runs out of combat (CGambitsContainer::Tick with supportOnly).
//
// (B3b, 2026-11-25: "Party member has Sleep -> Cure" did nothing once the last monster died; a member stayed asleep or petrified
// after the fight) The rules only ran in a fight. Now a squad mate that is not fighting, while you are not engaged either, runs a
// small part of its rules at the usual 2-3 second pace: the support rules. A support rule
//  - is for a party member (yourself, the party, the master, a Tank / Melee / Caster / Ranged member, the lowest HP member),
//    never for the enemy or "the target",
//  - is set off by a status: at least one of its conditions is "has status" or "has a status of a kind" (Sleep, Petrification,
//    Poison, Paralysis, a -na's effect ...),
//  - and does only spells (the spell itself must not be one cast on an enemy; checked where it is chosen).
// (2026-12-17, the owner: "a rule that fires wins") For a member of a player who uses plans a spell rule on a party member that is set
// off by low HP ("Party: HP below 75 % -> Cure") is one too (IsHpCondition): the cures of both Stock White Mage sets ran only
// while the healer fought itself. For everybody else they still do: the one switch is gambits_container.cpp HpRulesAreSupport.
// Everything else (buffs on a timer, weapon skills, attacks, job abilities) still runs in a fight only: a general out-of-combat
// buff scheduler is not part of this. In a fight every rule runs as before, in the order they are written.
//
// Free of engine types so it can be unit tested on its own (src/test/tests/gambits_support_tests.cpp). The numbers are those of
// G_TARGET, G_CONDITION and G_REACTION in gambits_container.h (asserted there).
namespace gambits::support
{

constexpr uint16_t TargetSelf           = 0;
constexpr uint16_t TargetParty          = 1;
constexpr uint16_t TargetMaster         = 3;
constexpr uint16_t TargetTank           = 4;
constexpr uint16_t TargetMelee          = 5;
constexpr uint16_t TargetRanged         = 6;
constexpr uint16_t TargetCaster         = 7;
constexpr uint16_t TargetPartyLowestHpp = 14;
constexpr uint16_t TargetEnemyAdd       = 15; // XI: Forever Offline (2026-12-14): G_TARGET::ENEMY_ADD
constexpr uint16_t TargetHealer         = 16; // XI: Forever Offline (2026-12-03): G_TARGET::HEALER
constexpr uint16_t TargetPartyFallen    = 17; // XI: Forever Offline (2026-12-13): G_TARGET::PARTY_FALLEN
constexpr uint16_t TargetMainTank       = 40; // XI: Forever Offline (alliances, 2026-12-13): G_TARGET::MAIN_TANK, OFF_TANK (40-49: alliances)
constexpr uint16_t TargetOffTank        = 41;

constexpr uint16_t ConditionStatus     = 9;
constexpr uint16_t ConditionStatusFlag = 11;

constexpr uint16_t ConditionHppLt      = 1;
constexpr uint16_t ConditionHpMissing  = 28;
constexpr uint16_t ConditionPartyCount = 45;
constexpr uint32_t CountHpBelow        = 0xF000; // PARTY_COUNT's filter "below N % HP": CountHpBelow + N, N 1-99

constexpr uint16_t ReactionMagic = 2;

constexpr auto IsPartyTarget(const uint16_t target) -> bool
{
    switch (target)
    {
        case TargetSelf:
        case TargetParty:
        case TargetMaster:
        case TargetTank:
        case TargetMelee:
        case TargetRanged:
        case TargetCaster:
        case TargetPartyLowestHpp:
        case TargetHealer:
        case TargetMainTank:
        case TargetOffTank:
            return true;
        default:
            return false;
    }
}

constexpr auto IsStatusCondition(const uint16_t condition) -> bool
{
    return condition == ConditionStatus || condition == ConditionStatusFlag;
}

// (2026-12-17) is this condition (as the rule holds it, with its subject) low HP of the one the rule is for, or of members of the
// party ("2 or more members below 75 %")? Not the HP of the enemy or of a pet, nor HP above a line: those set off no cure
constexpr auto IsHpCondition(const uint16_t raw, const uint32_t argument, const uint16_t target) -> bool
{
    const auto base    = squad::condsubject::BaseOf(raw);
    const auto subject = squad::condsubject::SubjectOf(raw);
    if (base == ConditionPartyCount)
    {
        const uint32_t filter = argument & 0xFFFF;
        return filter > CountHpBelow && filter < CountHpBelow + 100;
    }

    const bool itsTarget = subject == squad::condsubject::Subject::Target || (subject == squad::condsubject::Subject::Self && target == TargetSelf);
    return itsTarget && !squad::condsubject::UnknownSubject(raw) && (base == ConditionHppLt || base == ConditionHpMissing);
}

// target: the rule's target (its low byte, without the Bard role bits); anyStatus: one of its conditions is a status one;
// (or, for a member of a player who uses plans, a low HP one: IsHpCondition); actions: how many actions; magicActions: how many of them are spells
constexpr auto IsSupportRule(const uint16_t target, const bool anyStatus, const int actions, const int magicActions) -> bool
{
    return IsPartyTarget(target) && anyStatus && actions > 0 && actions == magicActions;
}

// (2026-11-30, Discord Cove "out of combat corsair rolls": "Self: Out of combat -> Chaos Roll" never fired) a rule that says
// "Out of combat" itself may also use job abilities in that pass (Phantom Roll, Samba-free buffs, Cover ...), as a player can
// use them between fights. Only for yourself or the party, as above; an ability that can go on an enemy (Provoke, Steal ...)
// is still refused where it is used (CGambitsContainer::Tick). Rules without "Out of combat" are unchanged: spells only.
// outOfCombat: one of its conditions is OUT_OF_COMBAT; abilityActions: how many actions are job abilities
constexpr auto IsOutOfCombatRule(const uint16_t target, const bool outOfCombat, const int actions, const int magicActions,
                                 const int abilityActions) -> bool
{
    return IsPartyTarget(target) && outOfCombat && actions > 0 && actions == magicActions + abilityActions;
}

// XI: Forever Offline (alliances, 2026-12-14, the Stock sleep rows) a spell rule on an add that says "Also out of combat" also
// runs while the member is not engaged itself: a sleeper that stands back still puts the adds that attack the party to sleep.
// The add target only offers monsters that fight the party, so nothing that stands idle is touched.
constexpr auto IsAddOutOfCombatRule(const uint16_t target, const bool outOfCombat, const int actions, const int magicActions) -> bool
{
    return target == TargetEnemyAdd && outOfCombat && actions > 0 && actions == magicActions;
}

// XI: Forever Offline (2026-12-13) a rule for a fallen party member (a Raise) runs in every pass: in a fight, between fights and
// while resting (it stands up for the cast) - most of them fall in a fight and are raised after it. Spells only.
constexpr auto IsFallenRule(const uint16_t target, const int actions, const int magicActions) -> bool
{
    return target == TargetPartyFallen && actions > 0 && actions == magicActions;
}

} // namespace gambits::support
