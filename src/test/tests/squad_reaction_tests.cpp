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

// XI: Forever Offline: interrupt rules run on every tick while the enemy acts (map/ai/helpers/squad_reaction.h).

#include "map/ai/helpers/squad_reaction.h"

#include <catch2/catch_test_macros.hpp>

#include <initializer_list>

using namespace squad::reaction;
using Ids = std::initializer_list<uint16_t>;

TEST_CASE("reaction: the conditions that react to what the enemy is doing", "[squad][reaction]")
{
    for (const uint16_t c : Ids{ 17, 18, 19, 20, 21, 29, 30, 31, 155, 159, 160 }) // readying WS / MS / JA, casting, debuff, elements, watchlist, area move / spell
    {
        CHECK(IsReactionCondition(c));
    }

    for (const uint16_t c : Ids{ 0, 1, 4, 9, 10, 12, 13, 14, 16, 22, 39, 50, 150, 158, 161 }) // always, HP, MP, status, enmity, SC, MB, random, timer, scope, not fought, hate below the tank's ...
    {
        CHECK_FALSE(IsReactionCondition(c));
    }
}

TEST_CASE("reaction: every tick while the enemy acts, until the mate acts", "[squad][reaction]")
{
    constexpr uintptr_t flash = 0x1000;
    uintptr_t           done  = 0;

    // the Goblin starts Flash: the PLD's rules run now
    CHECK(EarlyPassDue(true, true, flash, done));
    // Shield Bash was not ready (recast) this tick: the PLD is not busy, so the next tick tries again
    done = DoneKeyAfter(false, flash, done);
    CHECK(EarlyPassDue(true, true, flash, done));
    // it used Shield Bash: busy, so that Flash is done for it
    done = DoneKeyAfter(true, flash, done);
    CHECK_FALSE(EarlyPassDue(true, true, flash, done));
    // the next enemy action counts again
    CHECK(EarlyPassDue(true, true, 0x2000, done));
}

TEST_CASE("reaction: nothing changes without a reacting rule, an enemy action, or for other trusts", "[squad][reaction]")
{
    CHECK_FALSE(EarlyPassDue(true, false, 0x1000, 0)); // no casting / readying rule
    CHECK_FALSE(EarlyPassDue(true, true, 0, 0));       // the enemy is not acting
    CHECK_FALSE(EarlyPassDue(false, true, 0x1000, 0)); // not a squad mate
    static_assert(DoneKeyAfter(false, 0x1000, 7) == 7 && DoneKeyAfter(true, 0, 7) == 7);
}
