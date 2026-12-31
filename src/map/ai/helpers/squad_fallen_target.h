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

// XI: Forever Offline (2026-12-13, Discord krazy "possible to make a raise gambit?"): the target "Fallen party member"
// (G_TARGET::PARTY_FALLEN). Every other party target only ever picks someone alive, so no rule could Raise. Which knocked out
// member a Raise rule may pick, and when a bot that walks there gives up. Free of engine types (squad_fallen_target_tests.cpp).
namespace squad::fallen
{

// how far away a fallen member may be for a caster that can walk to it (a squad mate's body: CharHost::WalkToFallen)
constexpr float WalkReach = 40.0f;

// seconds: a walk that takes longer than this is given up, and that member is left alone for a while (no way there)
constexpr uint32_t WalkSeconds  = 20;
constexpr uint32_t LeaveSeconds = 30;
// seconds between two asks of the rule (2-3 s apart) after which a walk counts as a new one
constexpr uint32_t WalkGap = 8;
// seconds a walk keeps the fallen member for its caster (renewed while it walks)
constexpr uint32_t WalkClaim = 5;

enum class Pick : uint8_t
{
    No,      // not now
    InReach, // the spell reaches it
    WalkTo,  // out of reach, the caster can walk there
};

struct Facts
{
    bool  dead          = false;
    bool  sameZone      = false;
    bool  raisable      = false; // a player, or a fallen squad mate whose body waits for a Raise
    bool  raiseWaiting  = false; // a Raise (or Tractor) was already offered and not taken yet
    bool  raiseComing   = false; // someone else is casting one on it, or was asked to in party chat
    bool  otherWalks    = false; // another caster is on its way to it
    bool  leftAlone     = false; // this caster gave up walking there a moment ago
    // (2026-12-15) it took its Raise and is getting up (HP back, still dead until that has played): only with alliances
    // switched on, set by the container; off, as in the release
    bool  gettingUp     = false;
    float distance      = 0.0f;
    float castReach     = 0.0f;
    float walkReach     = 0.0f; // 0 = this caster does not walk
};

constexpr auto Judge(const Facts& f) -> Pick
{
    if (!f.dead || !f.sameZone || !f.raisable || f.raiseWaiting || f.raiseComing || f.gettingUp)
    {
        return Pick::No;
    }

    if (f.distance <= f.castReach)
    {
        return Pick::InReach; // (nearer than the one on its way: no reason to wait for it)
    }

    if (f.otherWalks || f.leftAlone || f.distance > f.walkReach)
    {
        return Pick::No;
    }

    return Pick::WalkTo;
}

// the second a walk began: an unbroken walk to the same member keeps its start
constexpr auto WalkSince(const bool sameMember, const uint32_t lastAsk, const uint32_t since, const uint32_t now) -> uint32_t
{
    return sameMember && since != 0 && now - lastAsk <= WalkGap ? since : now;
}

constexpr auto WalkTooLong(const uint32_t since, const uint32_t now) -> bool
{
    return now - since > WalkSeconds;
}

} // namespace squad::fallen
