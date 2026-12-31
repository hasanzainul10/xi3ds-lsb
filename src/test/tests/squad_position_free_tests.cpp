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

// XI: Forever Offline: position-free Trick Attack receiver and Cover reach for squad mates
// (map/utils/squad_position_free.h).

#include "map/utils/squad_position_free.h"

#include <catch2/catch_test_macros.hpp>

#include <vector>

using squad::position_free::CoverInReach;
using squad::position_free::IsTank;
using squad::position_free::PickTrickAttackTarget;
using squad::position_free::TrickAttackCandidate;

namespace
{
    constexpr uint32_t Thief = 10;

    auto member(uint32_t id, bool tank = false, bool enemysTarget = false, int64_t enmity = 0, float distance = 3.0f) -> TrickAttackCandidate
    {
        return { .id = id, .alive = true, .sameZone = true, .distanceToEnemy = distance, .tank = tank, .enemysTarget = enemysTarget, .enmity = enmity };
    }

    auto pickId(const std::vector<TrickAttackCandidate>& members) -> int64_t
    {
        const int i = PickTrickAttackTarget(members, Thief);
        return i < 0 ? -1 : static_cast<int64_t>(members[i].id);
    }
} // namespace

TEST_CASE("IsTank: the Gambits target Tank's rule")
{
    CHECK(IsTank(1, false));  // party role tank
    CHECK(IsTank(0, true));   // no role: Paladin / Rune Fencer
    CHECK_FALSE(IsTank(0, false));
    CHECK_FALSE(IsTank(2, true)); // a Paladin set to melee is not the tank
    CHECK_FALSE(IsTank(3, true));
    // (2026-12-01) several roles: 16 + mask, bit 1 = tank; 16 alone = by job
    CHECK(IsTank(16 + 1 + 4, false));  // Tank + Mage
    CHECK_FALSE(IsTank(16 + 2, true)); // a Paladin ticked as Melee only
    CHECK(IsTank(16, true));           // nothing ticked: by job
    CHECK_FALSE(IsTank(16, false));
    CHECK(IsTank(33, false));         // Tank + Healer
    CHECK(IsTank(47, false));         // all five roles
    CHECK_FALSE(IsTank(32, true));    // Healer only
    CHECK_FALSE(IsTank(49, false));   // outside the stored mask
    CHECK(pickId({ member(1, false, true, 200), member(2, IsTank(33, false)) }) == 2);
}

TEST_CASE("Trick Attack: a tank receives it, wherever it stands")
{
    // the tank is not the enemy's target and has less enmity than the mage: still the tank
    std::vector<TrickAttackCandidate> members = { member(1, false, true, 900), member(2, true, false, 100, 15.0f), member(Thief, false, false, 500) };
    CHECK(pickId(members) == 2);
}

TEST_CASE("Trick Attack: among several tanks, the enemy's target, then the most enmity, then the nearest")
{
    CHECK(pickId({ member(1, true, false, 900), member(2, true, true, 10), member(Thief) }) == 2);
    CHECK(pickId({ member(1, true, false, 100), member(2, true, false, 900), member(Thief) }) == 2);
    CHECK(pickId({ member(1, true, false, 0, 8.0f), member(2, true, false, 0, 4.0f), member(Thief) }) == 2);
    CHECK(pickId({ member(2, true), member(1, true), member(Thief) }) == 1); // all equal: the lower id (stable)
}

TEST_CASE("Trick Attack: no tank -> the enemy's target, else the most enmity")
{
    CHECK(pickId({ member(1, false, false, 900), member(2, false, true, 50), member(Thief) }) == 2);
    CHECK(pickId({ member(1, false, false, 300), member(2, false, false, 900), member(Thief) }) == 2);
}

TEST_CASE("Trick Attack: never the thief itself")
{
    // the thief is the tank, the enemy's target and has the most enmity: the next one is chosen
    CHECK(pickId({ { .id = Thief, .alive = true, .sameZone = true, .distanceToEnemy = 2.0f, .tank = true, .enemysTarget = true, .enmity = 5000 }, member(1, false, false, 200) }) == 1);
    // the thief alone with the enemy's attention and nobody with enmity: no receiver
    CHECK(pickId({ { .id = Thief, .alive = true, .sameZone = true, .distanceToEnemy = 2.0f, .tank = false, .enemysTarget = true, .enmity = 5000 }, member(1) }) == -1);
}

TEST_CASE("Trick Attack: dead, other zone or out of reach do not count")
{
    auto dead  = member(1, true, true, 900);
    dead.alive = false;
    auto away     = member(2, true, true, 900);
    away.sameZone = false;
    auto beyond = member(3, true, true, 900, squad::position_free::Reach + 0.5f); // (not "far": a Windows macro)
    CHECK(pickId({ dead, away, beyond, member(Thief) }) == -1);
    CHECK(pickId({ dead, away, beyond, member(4, false, false, 1), member(Thief) }) == 4);
    // exactly at the reach still counts
    CHECK(pickId({ member(5, true, false, 0, squad::position_free::Reach), member(Thief) }) == 5);
}

TEST_CASE("Trick Attack: nobody else -> none (the thief keeps its enmity, as without a receiver)")
{
    CHECK(pickId({ member(Thief) }) == -1);
    CHECK(pickId({}) == -1);
    CHECK(pickId({ member(1), member(2), member(Thief) }) == -1); // no tank, no target, no enmity
}

TEST_CASE("Cover: a squad mate Paladin covers while alive, in the zone and near the enemy")
{
    CHECK(CoverInReach(true, true, 2.0f));
    CHECK(CoverInReach(true, true, squad::position_free::Reach));
    CHECK_FALSE(CoverInReach(true, true, squad::position_free::Reach + 0.1f));
    CHECK_FALSE(CoverInReach(false, true, 2.0f));
    CHECK_FALSE(CoverInReach(true, false, 2.0f));
}
