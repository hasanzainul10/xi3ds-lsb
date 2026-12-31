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

#include <cstddef>
#include <cstdint>

// XI: Forever Offline (2026-12-13) what a gambit rule did the last time the engine looked at it, for the Gambits editor's
// status on each rule ("used 12 s ago", "condition 2 does not hold"). The rule loop only writes one of these numbers; the
// words, and anything that takes work to find out (MP, recast), are made when somebody asks (CGambitsContainer::RuleReports).
// The numbers are read by modules/custom/lua/squad_rule_notes.lua: add new ones last.
namespace gambits::note
{

enum class Reason : uint8_t
{
    NotLooked  = 0,  // not looked at since the rules were put in
    Used       = 1,  // it acted
    OnlyFight  = 2,  // out of combat, and the rule is not one for then
    Resting    = 3,  // the member rests in the fight, and the rule may not wake it
    Moving     = 4,  // "Out of combat" rule: the player has not stood still long enough
    OutOfPlace = 5,  // the member walks to its place in the fight
    NoTarget   = 6,  // nobody the rule's target means
    Condition  = 7,  // a condition does not hold (group = which)
    NothingFor = 8,  // the conditions hold, but the picked spell has nothing to do for anyone (Cure to fit, Remove ailment)
    NotReady   = 9,  // its action cannot be used now (detail says why, when it can)
    Refused    = 10, // the action was tried and did not start (detail)
    Turn       = 11, // a rule before it acted on this pass
    Walking    = 12, // on its way to a fallen member
    // XI: Forever Offline (alliances, 2026-12-13, squad_alliance.h)
    Gated      = 13, // its tactics gate: the rule is not in play now
    Held       = 14, // a hold call stops this kind of row (hold melee, hold magic, hold two-hours, kiting)
    OthersTurn = 15, // an "in turn" rule: another member takes this one; or an off tank's hate row while the main tank stands
    Asleep     = 16, // it would wake a sleeping monster that is not the kill target
};

enum class Detail : uint8_t
{
    None    = 0,
    Mp      = 1, // too little MP
    Recast  = 2, // the spell or ability is on recast
    Tp      = 3, // below 1000 TP
    Prepare = 4, // Sneak / Trick Attack: the member moves into position, or waits for its weapon skill
};

// which condition to name when no target met them all: the first one that failed on the target that met the most
struct ClosestMiss
{
    static constexpr uint8_t None = 0xFF;

    bool        any     = false;
    std::size_t bestMet = 0;
    uint8_t     group   = None;

    // one target was checked: how many of its condition groups held, and the first that did not (None = all held)
    constexpr void Take(const std::size_t met, const std::size_t firstFailed)
    {
        const uint8_t failed = firstFailed < None ? static_cast<uint8_t>(firstFailed) : None;
        if (!any || met > bestMet)
        {
            any     = true;
            bestMet = met;
            group   = failed;
        }
    }
};

// the reason when nobody was chosen
constexpr auto WhenNoTarget(const ClosestMiss& miss) -> Reason
{
    if (!miss.any)
    {
        return Reason::NoTarget;
    }

    return miss.group == ClosestMiss::None ? Reason::NothingFor : Reason::Condition;
}

// the reason when a target was chosen and the action was tried
constexpr auto WhenTried(const bool acted, const bool earlierRuleActed) -> Reason
{
    return acted ? Reason::Used : (earlierRuleActed ? Reason::Turn : Reason::Refused);
}

} // namespace gambits::note
