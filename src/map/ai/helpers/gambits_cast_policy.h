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

#include "data/enums/spell_family.h"
#include "entities/entity_id.h"

#include <optional>

class CBattleEntity;
class CCharEntity;
class CSpell;

namespace gambits::castpolicy
{

// XI: Forever Offline (unified gambits): the rules a companion's spell goes through before it starts, the same for a squad mate
// (CTrustController::Cast) and a character the gambit engine runs (gambit_char_controller.cpp):
// - a song or a self-only spell is cast on the caster; with squadRules, an enemy-only spell goes to the caster's enemy
// - a buff, cure, debuff or -na another companion of the party is casting on the same target waits (trust_cast_gate.h)
// Returns the target to cast on, or nothing when the spell must not start now.
auto Aim(CBattleEntity* POwner, CCharEntity* PMaster, const EntityId& target, CSpell* PSpell, bool squadRules) -> std::optional<EntityId>;

// another companion of the party is casting something that this spell on this target should wait for (the gate Aim uses). A rule
// for a party member asks it too, so it goes on to the next member instead of ending there.
auto CoveredByAnother(CCharEntity* PMaster, const CBattleEntity* PTarget, CSpell* PSpell) -> bool;

// another companion of the party is casting a spell of this family now, on anybody ("Curaga to fit": one at a time)
auto AnotherCasts(CCharEntity* PMaster, const CBattleEntity* POwner, xi::SpellFamily family) -> bool;

// a party member whose spells the gate above weighs: a trust, or a character the gambit engine runs
auto IsCompanionCaster(const CBattleEntity* PMember) -> bool;

} // namespace gambits::castpolicy
