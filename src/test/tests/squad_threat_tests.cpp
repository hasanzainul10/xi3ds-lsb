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

// XI: Forever Offline: which monsters are the party's fight (map/ai/helpers/squad_threat.h: B1 camp links and pets, F2 counts)
// and the comparisons of the count conditions; plus gambits_support.h (B3b: the rules a mate runs out of combat).

#include "map/ai/helpers/gambits_support.h"
#include "map/ai/helpers/squad_threat.h"

#include <catch2/catch_test_macros.hpp>

using squad::threat::CountMatches;
using squad::threat::Foe;
using squad::threat::IsPartyFoe;

namespace
{
constexpr auto foe(const float dist, const bool targetsParty, const bool partyEnmity) -> Foe
{
    return Foe{ .alive = true, .hostile = true, .distance = dist, .heightGap = 0.0f, .targetsParty = targetsParty, .partyEnmity = partyEnmity };
}
} // namespace

TEST_CASE("threat: a link that hits a party member inside the camp's reach is the camp's fight", "[squad][threat]")
{
    CHECK(IsPartyFoe(foe(12.0f, true, true), 20.0f));
    CHECK(IsPartyFoe(foe(12.0f, false, true), 20.0f)); // (enmity on one of you: a monster's pet that has not hit yet)
    CHECK(IsPartyFoe(foe(20.0f, true, false), 20.0f)); // (the edge counts)
}

TEST_CASE("threat: a monster only standing nearby is not", "[squad][threat]")
{
    CHECK_FALSE(IsPartyFoe(foe(5.0f, false, false), 20.0f));
}

TEST_CASE("threat: outside the reach, dead, not hostile, or on another floor is not", "[squad][threat]")
{
    CHECK_FALSE(IsPartyFoe(foe(20.5f, true, true), 20.0f));

    Foe dead = foe(5.0f, true, true);
    dead.alive = false;
    CHECK_FALSE(IsPartyFoe(dead, 20.0f));

    Foe pet = foe(5.0f, true, true);
    pet.hostile = false; // (a player's pet, a trust)
    CHECK_FALSE(IsPartyFoe(pet, 20.0f));

    Foe below = foe(5.0f, true, true);
    below.heightGap = -15.0f;
    CHECK_FALSE(IsPartyFoe(below, 20.0f));
    below.heightGap = 13.0f;
    CHECK(IsPartyFoe(below, 20.0f));
}

TEST_CASE("count: below, equal to and above the threshold, every comparison", "[squad][count]")
{
    // 0 at least, 1 exactly, 2 at most, 3 more than, 4 fewer than
    CHECK_FALSE(CountMatches(1, 0, 2));
    CHECK(CountMatches(2, 0, 2));
    CHECK(CountMatches(3, 0, 2));

    CHECK_FALSE(CountMatches(1, 1, 2));
    CHECK(CountMatches(2, 1, 2));
    CHECK_FALSE(CountMatches(3, 1, 2));

    CHECK(CountMatches(1, 2, 2));
    CHECK(CountMatches(2, 2, 2));
    CHECK_FALSE(CountMatches(3, 2, 2));

    CHECK_FALSE(CountMatches(1, 3, 2));
    CHECK_FALSE(CountMatches(2, 3, 2));
    CHECK(CountMatches(3, 3, 2));

    CHECK(CountMatches(1, 4, 2));
    CHECK_FALSE(CountMatches(2, 4, 2));
    CHECK_FALSE(CountMatches(3, 4, 2));

    CHECK(CountMatches(5, 7, 2)); // (an unknown comparison is "at least")
}

TEST_CASE("fight on: the mate keeps its monster while it is still the party's fight, else the nearest", "[squad][fighton]")
{
    using squad::threat::FightOnPick;
    constexpr uint32_t foes[] = { 30, 20, 10 }; // nearest first

    CHECK(FightOnPick(20, foes, 3) == 20); // still fighting the party: keep it (no switching to a nearer one)
    CHECK(FightOnPick(99, foes, 3) == 30); // its monster is no longer part of it: the nearest
    CHECK(FightOnPick(0, foes, 3) == 30);  // not fighting yet: the nearest
    CHECK(FightOnPick(20, foes, 0) == 0);  // no fight left: let go
    CHECK(FightOnPick(0, nullptr, 0) == 0);
    static_assert(squad::threat::FightOnRadius == 25.0f);
}

TEST_CASE("support rules: status-triggered spells on party members only", "[gambits][support]")
{
    using namespace gambits::support;
    // Party member has Sleep -> Cure; Self has Petrification -> Stona; lowest HP member has Poison -> Poisona
    CHECK(IsSupportRule(TargetParty, true, 1, 1));
    CHECK(IsSupportRule(TargetSelf, true, 1, 1));
    CHECK(IsSupportRule(TargetPartyLowestHpp, true, 1, 1));
    CHECK(IsSupportRule(TargetTank, true, 1, 1));
    CHECK(IsSupportRule(TargetMaster, true, 1, 1));

    CHECK_FALSE(IsSupportRule(TargetParty, false, 1, 1)); // "missing Protect -> Protect": in a fight only ("HP below 50% -> Cure": below)
    CHECK_FALSE(IsSupportRule(2, true, 1, 1));            // the enemy (TARGET)
    CHECK_FALSE(IsSupportRule(8, true, 1, 1));            // TOP_ENMITY needs a fight
    CHECK_FALSE(IsSupportRule(13, true, 1, 1));           // TRIGGER_TARGET_ACTION_SELF looks at the enemy
    CHECK_FALSE(IsSupportRule(TargetParty, true, 1, 0));  // a job ability
    CHECK_FALSE(IsSupportRule(TargetParty, true, 2, 1));  // a spell and an ability
    CHECK_FALSE(IsSupportRule(TargetParty, true, 0, 0));  // nothing to do

    CHECK(IsStatusCondition(ConditionStatus));
    CHECK(IsStatusCondition(ConditionStatusFlag));
    CHECK_FALSE(IsStatusCondition(10)); // NOT_STATUS ("missing Protect"): a buff timer, not part of this
}

// (2026-12-17) for a member of a player who uses plans a low HP condition makes a spell rule on a party member a support rule
TEST_CASE("support rules: which conditions are low HP of a party member", "[gambits][support]")
{
    using namespace gambits::support;
    using squad::condsubject::Encode;
    using squad::condsubject::Subject;
    constexpr uint32_t number = 2 << 16; // ("2 or more")

    CHECK(IsHpCondition(ConditionHppLt, 75, TargetParty)); // "Party: HP below 75 % -> Cure"
    CHECK(IsHpCondition(ConditionHppLt, 50, TargetSelf));
    CHECK(IsHpCondition(ConditionHpMissing, 300, TargetPartyLowestHpp));
    CHECK(IsHpCondition(Encode(ConditionHppLt, Subject::Self), 50, TargetSelf));
    CHECK(IsHpCondition(ConditionPartyCount, number | (CountHpBelow + 75), TargetSelf)); // "2 or more below 75 % -> Curaga"

    CHECK_FALSE(IsHpCondition(2, 75, TargetParty));                                             // HP at or above a line
    CHECK_FALSE(IsHpCondition(3, 75, TargetParty));                                             // MP
    CHECK_FALSE(IsHpCondition(Encode(ConditionHppLt, Subject::Enemy), 25, TargetParty));        // the enemy's HP
    CHECK_FALSE(IsHpCondition(Encode(ConditionHppLt, Subject::Pet), 25, TargetSelf));           // the pet's HP
    CHECK_FALSE(IsHpCondition(Encode(ConditionHppLt, Subject::Self), 50, TargetParty));         // its own HP, for someone else
    CHECK_FALSE(IsHpCondition(static_cast<uint16_t>(5 * 0x1000 + ConditionHppLt), 50, TargetParty)); // a subject not known here
    CHECK_FALSE(IsHpCondition(ConditionPartyCount, number, TargetSelf));                        // a count of members, whatever their HP
    CHECK_FALSE(IsHpCondition(ConditionPartyCount, number | 0xFFFE, TargetSelf));               // asleep (a status rule's own)
}

TEST_CASE("support rules: an \"Out of combat\" rule may use job abilities too", "[gambits][support]")
{
    using namespace gambits::support;
    // (2026-11-30, Discord Cove) "Self: Out of combat -> Chaos Roll", "Party: Out of combat -> Hunter's Roll"
    CHECK(IsOutOfCombatRule(TargetSelf, true, 1, 0, 1));
    CHECK(IsOutOfCombatRule(TargetParty, true, 1, 0, 1));
    CHECK(IsOutOfCombatRule(TargetParty, true, 1, 1, 0)); // a spell (Protectra), as before
    CHECK(IsOutOfCombatRule(TargetSelf, true, 2, 1, 1));  // a spell and an ability

    CHECK_FALSE(IsOutOfCombatRule(TargetSelf, false, 1, 0, 1)); // without "Out of combat": abilities stay in fights
    CHECK_FALSE(IsOutOfCombatRule(2, true, 1, 0, 1));           // the enemy (TARGET)
    CHECK_FALSE(IsOutOfCombatRule(12, true, 1, 0, 1));          // TRIGGER_SELF_ACTION_TARGET acts on the enemy
    CHECK_FALSE(IsOutOfCombatRule(TargetSelf, true, 1, 0, 0));  // a weapon skill / ranged attack
    CHECK_FALSE(IsOutOfCombatRule(TargetSelf, true, 0, 0, 0));  // nothing to do

    // a status rule with a job ability is still in fights only (unchanged)
    CHECK_FALSE(IsSupportRule(TargetParty, true, 1, 0));
}
