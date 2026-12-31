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

#include <algorithm>
#include <array>
#include <cstddef>
#include <cstdint>

// XI: Forever Offline (2026-12-16, Discord: "Best Enspell for its weakness" does nothing when the mate does not know the best
// one): which Enspell element the action takes. Free of engine types so it can be unit tested on its own
// (squad_enspell_pick_tests.cpp).
//
// The engine's own pick (CMobSpellContainer::EnSpellAgainstTargetWeakness) takes the one element of all eight that the enemy
// resists least and asks for that element's Enspell only. Two gaps: a mate that does not know that Enspell (too low, or not
// enough MP) cast nothing at all, and an enemy that resists Light or Dark least (no Enspell of those) got nothing either.
// Here only the six elements with an Enspell count, in order of the enemy's resistance (least first; a tie keeps the
// game's order Fire, Ice, Wind, Earth, Thunder, Water), and the first one the mate can cast is taken.
namespace squad::enspell
{

inline constexpr std::size_t Elements = 6; // Fire, Ice, Wind, Earth, Thunder, Water

// The element to cast (0 = Fire ... 5 = Water), or -1 for nothing.
// ranks:    the enemy's resistance rank of each element (lower = takes more).
// isOn:     that element's Enspell (I or II) is on the mate.
// castable: the mate can cast that element's Enspell now (knows it, has the MP, not on recast).
// Going down the order, an element whose Enspell is already on ends the search: nothing is cast, so a better Enspell is
// never replaced by a worse one (the better one on recast right after casting it, the mate short of its MP).
template <typename IsOn, typename Castable>
auto Pick(const std::array<int16_t, Elements>& ranks, IsOn&& isOn, Castable&& castable) -> int
{
    std::array<int, Elements> order{};
    for (std::size_t i = 0; i < Elements; ++i)
    {
        order[i] = static_cast<int>(i);
    }

    std::stable_sort(order.begin(), order.end(), [&ranks](const int a, const int b)
                     {
                         return ranks[static_cast<std::size_t>(a)] < ranks[static_cast<std::size_t>(b)];
                     });

    for (const int element : order)
    {
        if (isOn(element))
        {
            return -1;
        }

        if (castable(element))
        {
            return element;
        }
    }

    return -1;
}

} // namespace squad::enspell
