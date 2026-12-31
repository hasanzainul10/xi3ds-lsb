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

// XI: Forever Offline (2026-12-16): "Best Enspell for its weakness" with a fallback (map/ai/helpers/squad_enspell_pick.h).

#include "map/ai/helpers/squad_enspell_pick.h"

#include <catch2/catch_test_macros.hpp>

using squad::enspell::Pick;

namespace
{
constexpr int Fire    = 0;
constexpr int Ice     = 1;
constexpr int Wind    = 2;
constexpr int Earth   = 3;
constexpr int Thunder = 4;
constexpr int Water   = 5;

// a worm (ecosystems.yaml species worm): Fire -2, Ice -2, Wind -3, Earth +2, Thunder -2, Water -2 (Light -3 is not here)
constexpr std::array<int16_t, 6> Worm = { -2, -2, -3, 2, -2, -2 };

auto none = [](int)
{
    return false;
};
auto all = [](int)
{
    return true;
};
} // namespace

TEST_CASE("enspell: the element the enemy resists least", "[squad][enspell]")
{
    CHECK(Pick(Worm, none, all) == Wind); // a worm: Enaero
}

TEST_CASE("enspell: a tie keeps the game's order", "[squad][enspell]")
{
    constexpr std::array<int16_t, 6> neutral = { 0, 0, 0, 0, 0, 0 };
    CHECK(Pick(neutral, none, all) == Fire);
    constexpr std::array<int16_t, 6> iceAndThunder = { 1, -1, 1, 1, -1, 1 };
    CHECK(Pick(iceAndThunder, none, all) == Ice);
}

TEST_CASE("enspell: the best one unknown, the next one is cast", "[squad][enspell]")
{
    const auto noWind = [](int e)
    {
        return e != Wind;
    };
    CHECK(Pick(Worm, none, noWind) == Fire); // Wind -3 unknown; Fire is the first of the -2s

    const auto onlyThunder = [](int e)
    {
        return e == Thunder;
    };
    CHECK(Pick(Worm, none, onlyThunder) == Thunder);
}

TEST_CASE("enspell: nothing known, nothing cast", "[squad][enspell]")
{
    CHECK(Pick(Worm, none, none) == -1);
}

TEST_CASE("enspell: the best Enspell on, nothing is cast", "[squad][enspell]")
{
    const auto windOn = [](int e)
    {
        return e == Wind;
    };
    CHECK(Pick(Worm, windOn, all) == -1);
}

TEST_CASE("enspell: a worse Enspell on is replaced by a better one", "[squad][enspell]")
{
    const auto earthOn = [](int e)
    {
        return e == Earth;
    };
    CHECK(Pick(Worm, earthOn, all) == Wind);
}

TEST_CASE("enspell: a better Enspell on is kept while the best can not be cast", "[squad][enspell]")
{
    // Enaero best but on recast / short of MP; Enfire already on: keep it, do not drop to Enblizzard
    const auto fireOn = [](int e)
    {
        return e == Fire;
    };
    const auto notWind = [](int e)
    {
        return e != Wind;
    };
    CHECK(Pick(Worm, fireOn, notWind) == -1);
}

TEST_CASE("enspell: an enemy that resists Light or Dark least still gets one", "[squad][enspell]")
{
    // an undead-like enemy: Light is not among the six; Fire is the least resisted of them
    constexpr std::array<int16_t, 6> undead = { -1, 1, 1, 1, 1, 1 };
    CHECK(Pick(undead, none, all) == Fire);
}

TEST_CASE("enspell: the last element in the order", "[squad][enspell]")
{
    const auto onlyWater = [](int e)
    {
        return e == Water;
    };
    CHECK(Pick(Worm, none, onlyWater) == Water);
}
