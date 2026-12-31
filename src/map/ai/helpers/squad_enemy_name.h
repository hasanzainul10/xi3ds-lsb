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
#include <cstdint>
#include <string_view>

// XI: Forever Offline (2026-12-13): the numbers behind the conditions HATE_LT / HATE_GTE, ENEMY_NAMED / NOT_ENEMY_NAMED and
// ENEMY_MOVE (gambits_container.cpp). Free of engine types so it can be unit tested on its own
// (src/test/tests/squad_enemy_name_tests.cpp).
namespace squad::enemyname
{

// A condition's argument is one number, so a name travels as a hash of its plain form: capitals and digits, every run of
// other characters one "_", apostrophes left out. "Selh'teus" = SELHTEUS, "Goblin Thug" = Goblin_Thug = GOBLIN_THUG.
// squad_rulesets.lua R.nameHash makes the same number: change both or neither.
constexpr uint64_t HashModulus = 2147483647; // (2^31 - 1: the number fits a signed 32-bit value and a Lua number)

constexpr auto HashName(const std::string_view name) -> uint32_t
{
    uint64_t hash    = 7;
    bool     any     = false;
    bool     pending = false;
    for (const char raw : name)
    {
        if (raw == '\'')
        {
            continue;
        }

        const char c    = (raw >= 'a' && raw <= 'z') ? static_cast<char>(raw - 'a' + 'A') : raw;
        const bool word = (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9');
        if (!word)
        {
            pending = any;
            continue;
        }

        if (pending)
        {
            hash    = (hash * 31 + static_cast<uint64_t>('_')) % HashModulus;
            pending = false;
        }

        hash = (hash * 31 + static_cast<uint64_t>(c)) % HashModulus;
        any  = true;
    }

    return any ? static_cast<uint32_t>(hash) : 0;
}

// is this one of the names the rule means (0 = no name: never)
constexpr auto IsNamed(const std::string_view name, const uint32_t wanted) -> bool
{
    return wanted != 0 && HashName(name) == wanted;
}

// a member's enmity in percent of the highest on that monster's list (100 = it has the most; nobody has any: 0)
constexpr auto HatePercent(const int64_t mine, const int64_t highest) -> int32_t
{
    if (highest <= 0 || mine <= 0)
    {
        return 0;
    }

    return static_cast<int32_t>(std::min<int64_t>(100, mine * 100 / highest));
}

} // namespace squad::enemyname
