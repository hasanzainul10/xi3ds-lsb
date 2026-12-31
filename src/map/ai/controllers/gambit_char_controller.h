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

#include "player_controller.h"

#include <memory>

namespace gambits
{

class CGambitsContainer;
class IGambitsHost;

} // namespace gambits

// XI: Forever Offline (unified gambits): a character whose combat actions the gambit engine decides - a bot player in a real
// player's party, or the player with gambits switched on. It is a CPlayerController in every other way: a client's (or a
// bot's) own commands go through it as before. The engine runs on the AI tick (400 ms), as a squad mate's does, and acts
// through the player's own action rules (learned spells, recasts and charges, the lock after a spell, facing).
// Installed and removed with setGambitsEnabled (lua_base_entity.cpp); the rules go in with addGambit, as for a squad mate.
class CGambitCharController : public CPlayerController
{
public:
    explicit CGambitCharController(CCharEntity* PChar);
    ~CGambitCharController() override;

    DISALLOW_COPY_AND_MOVE(CGambitCharController);

    auto Tick(timer::time_point tick) -> Task<void> override;
    auto Cast(EntityId target, xi::Spell spellid) -> bool override;
    auto Ability(EntityId target, uint16 abilityid) -> bool override;
    auto WeaponSkill(EntityId target, uint16 wsid) -> bool override;
    auto RangedAttack(EntityId target) -> bool override;

    // the engine, or nullptr while it is switched off (SetEnabled)
    auto Gambits() const -> gambits::CGambitsContainer*;

    // on / off without replacing the controller (setGambitsEnabled): replacing it could free it while one of its own actions
    // calls a script that switches the engine off. Off clears the rules; the controller then acts as a CPlayerController.
    void SetEnabled(bool enabled);

    // the state of the player's controller it replaces (the lock after a spell, the last attack and weapon skill)
    void CopyStateFrom(CPlayerController* PFrom);

    // the real player this character answers to (the engine's "master"): its character id, 0 = itself
    void SetLeaderId(uint32 charId);
    auto LeaderId() const -> uint32;

    // a player's own command (an action from the client) pauses the engine for a moment (FF12: the manual command first)
    void PauseUntil(timer::time_point until);

private:
    // whether its player walks or stands, for the rules that wait until he stands
    void WatchMaster(timer::time_point tick);

    std::unique_ptr<gambits::CGambitsContainer> m_Gambits;
    gambits::IGambitsHost*                      m_Host{ nullptr }; // (a CharHost, owned by m_Gambits)
    uint32                                      m_LeaderId{ 0 };
    bool                                        m_Enabled{ true };
    timer::time_point                           m_PausedUntil{};
    position_t                                  m_MasterStillPos{};   // where its player last stood still
    timer::time_point                           m_MasterStillSince{}; // ...and since when
};
