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

#include <array>
#include <cstddef>
#include <cstdint>
#include <optional>
#include <vector>

#include "common/lua.h"
#include "squad_cond_subject.h"

namespace squad::alliance
{

// XI: Forever Offline (alliances, 2026-12-14) whether alliances are switched on (the world rule SQUAD_ALLIANCES, read once in
// Lua by squad.lua xi.squad.alliancesOn). alliance.lua sets up the table xi.alliance only when they are, so the engine asks
// for that table and never reads the setting itself. Off, the engine paths that would change play behave as release
// v0.4.28 does.
// (2026-12-15) Read once: the setting needs a map server restart, and the engine asks many times per tick. The answer is kept
// only once alliance.lua has decided (it sets xi.squad.allianceDecided on both ways, right before xi.alliance); asked earlier, it is
// "off" for that call and asked again next time. A test sets the answer with SetSwitchForTest and clears it with
// ForgetSwitch (the next call reads Lua again).
inline auto SwitchState() -> std::optional<bool>&
{
    static std::optional<bool> state;
    return state;
}

inline void SetSwitchForTest(const bool on)
{
    SwitchState() = on;
}

inline void ForgetSwitch()
{
    SwitchState().reset();
}

// (2026-12-15) with alliances switched off a rule with an alliance target (40-49) or condition (150-179) is refused
// (CGambitsContainer::AddGambit), as the release refuses what it does not know
inline auto RuleRefused(const uint16_t target, const std::vector<uint16_t>& conditions, const bool on) -> bool
{
    if (on)
    {
        return false;
    }

    if (target >= 40 && target <= 49)
    {
        return true;
    }

    // (2026-12-16, review 2 finding 2) a condition about a subject (SELF, ENEMY ...) carries it in the high bits: its base id
    // decides (squad_cond_subject.h)
    for (const auto condition : conditions)
    {
        const auto base = squad::condsubject::BaseOf(condition);
        if (base >= 150 && base <= 179)
        {
            return true;
        }
    }

    return false;
}

// (2026-12-15, CGambitsContainer::AddGambit) after the alliance marks are taken out of a rule's condition groups: a group they
// emptied is dropped (it held marks only); a group that came empty stays, as in the release (the rule then never fires).
// hadAny: per group, whether it held a condition before the marks went
template <typename Group>
void DropEmptiedGroups(std::vector<Group>& groups, const std::vector<bool>& hadAny)
{
    std::vector<Group> kept;
    for (std::size_t i = 0; i < groups.size(); ++i)
    {
        const bool emptied = i < hadAny.size() && hadAny[i] && groups[i].predicates.empty();
        if (!emptied)
        {
            kept.push_back(std::move(groups[i]));
        }
    }

    groups = std::move(kept);
}

// (2026-12-15, bots.cpp) a bot in a party leaves it for an invite: a party invite always; an alliance invite only with
// alliances switched off (on, an alliance invite is for the party's leader and the standard handler delivers it)
inline auto BotLeavesForInvite(const bool grouped, const bool partyInvite, const bool on) -> bool
{
    if (!grouped)
    {
        return false;
    }

    if (partyInvite)
    {
        return true;
    }

    return !on;
}

inline auto SwitchedOn() -> bool
{
    auto& state = SwitchState();
    if (state.has_value())
    {
        return *state;
    }

    if (!lua["xi"]["squad"]["allianceDecided"].get<sol::optional<bool>>().value_or(false))
    {
        return false; // (alliance.lua has not loaded yet: not kept)
    }

    state = lua["xi"]["alliance"].get<sol::optional<sol::table>>().has_value();
    return *state;
}

} // namespace squad::alliance
