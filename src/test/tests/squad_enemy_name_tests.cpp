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

#include <catch2/catch_test_macros.hpp>

#include "map/ai/helpers/squad_enemy_name.h"

namespace en = squad::enemyname;

TEST_CASE("squad enemy name: every way the game writes a name is the same name", "[squad][gambits]")
{
    REQUIRE(en::HashName("Goblin_Thug") == en::HashName("GOBLIN_THUG"));
    REQUIRE(en::HashName("Goblin Thug") == en::HashName("GOBLIN_THUG"));
    REQUIRE(en::HashName("Selh'teus") == en::HashName("SELHTEUS"));
    REQUIRE(en::HashName("self-destruct_cluster_2") == en::HashName("SELF_DESTRUCT_CLUSTER_2"));
    REQUIRE(en::HashName("_Maat_ ") == en::HashName("MAAT"));
}

TEST_CASE("squad enemy name: other names are other names, and no name matches nothing", "[squad][gambits]")
{
    REQUIRE(en::HashName("Goblin_Thug") != en::HashName("Goblin_Thugs"));
    REQUIRE(en::HashName("GOBLINTHUG") != en::HashName("GOBLIN_THUG"));
    REQUIRE(en::HashName("") == 0);
    REQUIRE(en::HashName("--'") == 0);
    REQUIRE_FALSE(en::IsNamed("", 0));
    REQUIRE_FALSE(en::IsNamed("Maat", 0));
    REQUIRE(en::IsNamed("Maat", en::HashName("MAAT")));
}

TEST_CASE("squad enemy name: the number the server's Lua makes (R.nameHash, test_squad_hate_name.lua)", "[squad][gambits]")
{
    // M A = (7 * 31 + 77) * 31 + 65
    REQUIRE(en::HashName("MA") == 9179);
    REQUIRE(en::HashName("HUNDRED_FISTS") < en::HashModulus);
}

TEST_CASE("squad enemy name: enmity in percent of the highest", "[squad][gambits]")
{
    REQUIRE(en::HatePercent(8500, 10000) == 85);
    REQUIRE(en::HatePercent(7999, 10000) == 79);
    REQUIRE(en::HatePercent(10000, 10000) == 100);
    REQUIRE(en::HatePercent(0, 10000) == 0);
    REQUIRE(en::HatePercent(0, 0) == 0);
    REQUIRE(en::HatePercent(60000, 60000) == 100);
}
