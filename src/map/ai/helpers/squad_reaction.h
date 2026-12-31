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

// XI: Forever Offline (2026-11-30, the owner: a squad Paladin's "Enemy: casting -> Shield Bash" came too late for a Goblin's
// Flash): a mate's rules run every 2-3 s (CGambitsContainer::Tick), and a short cast (Flash, about 0.5 s) is over before the
// next pass sees it. Now, while the mate's own target is casting, readying a TP move or weapon skill, or using a job ability,
// and the mate has a rule whose condition reacts to that (casting / readying), its rules run on every tick, in their usual
// order (a rule above may still act first), until the mate starts an action (it is then busy: done for that enemy action)
// or the enemy action ends. A reaction that was not possible on one tick (recast, a step out of range) is tried again on
// the next. Squad mates only; every other trust keeps the inherited cadence.
// Free of engine types so it can be unit tested on its own (src/test/tests/squad_reaction_tests.cpp). The numbers are those of
// G_CONDITION in gambits_container.h.
namespace squad::reaction
{

// the conditions that react to what the enemy is doing right now
constexpr auto IsReactionCondition(const uint16_t condition) -> bool
{
    switch (condition)
    {
        case 17: // READYING_WS
        case 18: // READYING_MS
        case 19: // READYING_JA
        case 20: // CASTING_MA
        case 21: // CASTING_DEBUFF
        case 29: // CASTING_ELEMENT_MA
        case 30: // CAST_ELE_MA_SELF
        case 31: // CASTING_ELE_MA_AOE
        case 90: // ENEMY_MOVE
        case 155: // ENEMY_WATCH (alliances: the enemy starts something on a watchlist)
        case 159: // READYING_MS_AOE (alliances, 2026-12-14: a TP move that hits an area)
        case 160: // CASTING_MA_AOE (alliances, 2026-12-14: a spell that hits an area)
            return true;
        default:
            return false;
    }
}

// actionKey: which enemy action is going on now (0 = none); doneKey: the action the mate already reacted to (it started an
// action of its own while that one went on)
constexpr auto EarlyPassDue(const bool squadMate, const bool hasReactionRule, const uintptr_t actionKey, const uintptr_t doneKey) -> bool
{
    return squadMate && hasReactionRule && actionKey != 0 && actionKey != doneKey;
}

// the mate is busy (casting, an ability ...) while the enemy action goes on: it acted, so that enemy action is done for it
constexpr auto DoneKeyAfter(const bool mateBusy, const uintptr_t actionKey, const uintptr_t doneKey) -> uintptr_t
{
    return (mateBusy && actionKey != 0) ? actionKey : doneKey;
}

} // namespace squad::reaction
