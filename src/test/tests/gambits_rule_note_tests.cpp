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

// XI: Forever Offline: the status of a gambit rule for the Gambits editor (map/ai/helpers/gambits_rule_note.h).

#include "map/ai/helpers/gambits_rule_note.h"

#include <catch2/catch_test_macros.hpp>

using gambits::note::ClosestMiss;
using gambits::note::Reason;
using gambits::note::WhenNoTarget;
using gambits::note::WhenTried;

TEST_CASE("rule note: the condition named is the one on the target that came closest", "[squad][rulenote]")
{
    ClosestMiss miss;
    CHECK(WhenNoTarget(miss) == Reason::NoTarget);

    miss.Take(0, 0);
    miss.Take(2, 2);
    miss.Take(1, 0);
    CHECK(miss.group == 2);
    CHECK(WhenNoTarget(miss) == Reason::Condition);
}

TEST_CASE("rule note: the first of two equally close targets decides", "[squad][rulenote]")
{
    ClosestMiss miss;
    miss.Take(1, 1);
    miss.Take(1, 0);
    CHECK(miss.group == 1);
}

TEST_CASE("rule note: every condition held, but the picked spell had nothing to do", "[squad][rulenote]")
{
    ClosestMiss miss;
    miss.Take(2, ClosestMiss::None);
    miss.Take(1, 1);
    CHECK(miss.group == ClosestMiss::None);
    CHECK(WhenNoTarget(miss) == Reason::NothingFor);
}

TEST_CASE("rule note: an action that did not start after another rule acted only lost its turn", "[squad][rulenote]")
{
    CHECK(WhenTried(true, false) == Reason::Used);
    CHECK(WhenTried(true, true) == Reason::Used);
    CHECK(WhenTried(false, true) == Reason::Turn);
    CHECK(WhenTried(false, false) == Reason::Refused);
}
