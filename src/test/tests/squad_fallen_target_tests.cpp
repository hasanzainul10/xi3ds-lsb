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

// XI: Forever Offline: the Gambits target "Fallen party member" (map/ai/helpers/squad_fallen_target.h) and the passes its rules
// run in (gambits_support.h IsFallenRule).

#include "map/ai/helpers/gambits_support.h"
#include "map/ai/helpers/squad_fallen_target.h"

#include <catch2/catch_test_macros.hpp>

using squad::fallen::Facts;
using squad::fallen::Judge;
using squad::fallen::Pick;

namespace
{
constexpr auto fallen(const float distance, const float walkReach = squad::fallen::WalkReach) -> Facts
{
    return Facts{ .dead = true, .sameZone = true, .raisable = true, .distance = distance, .castReach = 26.0f, .walkReach = walkReach };
}
} // namespace

TEST_CASE("fallen: a knocked out member is raised from where the caster stands, or walked to", "[squad][fallen]")
{
    CHECK(Judge(fallen(5.0f)) == Pick::InReach);
    CHECK(Judge(fallen(26.0f)) == Pick::InReach);
    CHECK(Judge(fallen(30.0f)) == Pick::WalkTo);
    CHECK(Judge(fallen(41.0f)) == Pick::No);
    CHECK(Judge(fallen(30.0f, 0.0f)) == Pick::No); // (your own character, a Classic trust: it never walks)
}

TEST_CASE("fallen: not someone standing, elsewhere, or who cannot be raised", "[squad][fallen]")
{
    Facts f = fallen(5.0f);
    f.dead  = false;
    CHECK(Judge(f) == Pick::No);

    f          = fallen(5.0f);
    f.sameZone = false;
    CHECK(Judge(f) == Pick::No);

    f          = fallen(5.0f);
    f.raisable = false;
    CHECK(Judge(f) == Pick::No);
}

TEST_CASE("fallen: one Raise is enough", "[squad][fallen]")
{
    Facts f        = fallen(5.0f);
    f.raiseWaiting = true;
    CHECK(Judge(f) == Pick::No);

    f             = fallen(5.0f);
    f.raiseComing = true;
    CHECK(Judge(f) == Pick::No);

    // another caster is walking there: one that already reaches it casts, one that would have to walk too does not
    f            = fallen(5.0f);
    f.otherWalks = true;
    CHECK(Judge(f) == Pick::InReach);
    f.distance = 30.0f;
    CHECK(Judge(f) == Pick::No);
}

TEST_CASE("fallen: a walk that gets nowhere is given up", "[squad][fallen]")
{
    using namespace squad::fallen;
    CHECK(WalkSince(false, 0, 0, 1000) == 1000);
    CHECK(WalkSince(true, 1000, 1000, 1003) == 1000);  // (the same walk)
    CHECK(WalkSince(true, 1000, 1000, 1009) == 1009);  // (asked again much later: a new one)
    CHECK(WalkSince(false, 1000, 1000, 1003) == 1003); // (another member)
    CHECK_FALSE(WalkTooLong(1000, 1020));
    CHECK(WalkTooLong(1000, 1021));

    Facts f     = fallen(30.0f);
    f.leftAlone = true;
    CHECK(Judge(f) == Pick::No);
    f.distance = 20.0f;
    CHECK(Judge(f) == Pick::InReach); // (it reaches it after all)
}

TEST_CASE("fallen: its rules run between fights and while resting, spells only", "[squad][fallen]")
{
    using namespace gambits::support;
    CHECK(IsFallenRule(TargetPartyFallen, 1, 1));
    CHECK_FALSE(IsFallenRule(TargetPartyFallen, 1, 0));
    CHECK_FALSE(IsFallenRule(TargetPartyFallen, 0, 0));
    CHECK_FALSE(IsFallenRule(TargetParty, 1, 1));
    CHECK_FALSE(IsPartyTarget(TargetPartyFallen)); // (the abilities of an "Out of combat" rule are for the living)
}
