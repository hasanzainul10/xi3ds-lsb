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

#include "gambits_cast_policy.h"

#include "gambits_host.h"
#include "squad_spell_target.h"
#include "trust_cast_gate.h"

#include "ai/ai_container.h"
#include "ai/states/magic_state.h"
#include "entities/char_entity.h"
#include "entities/trust_entity.h"
#include "spell.h"
#include "status_effect_container.h"

namespace gambits::castpolicy
{

auto IsCompanionCaster(const CBattleEntity* PMember) -> bool
{
    if (PMember->objtype == TYPE_TRUST)
    {
        return true;
    }

    return PMember->objtype == TYPE_PC && ContainerOf(const_cast<CBattleEntity*>(PMember)) != nullptr;
}

namespace
{

// the spell as trust_cast_gate.h weighs it
auto GateOf(CSpell* PSpell) -> trust::castgate::Buff
{
    auto family = static_cast<uint16>(PSpell->getSpellFamily());
    // (2026-12-26) spells that share a family without doing the same: each -na removes something else, and a Stun does not
    // stand in for a Bind
    if (PSpell->isNa() || PSpell->getSpellFamily() == xi::SpellFamily::Status)
    {
        family = 0;
    }

    const auto aoe  = PSpell->getAOE();
    const bool area = PSpell->getRadius() > 0.0f && (aoe == xi::SpellAoe::Radial || aoe == xi::SpellAoe::Conal || aoe == xi::SpellAoe::Pianissimo);
    return { .id = static_cast<uint16>(PSpell->getID()), .family = family, .area = area };
}

} // namespace

auto CoveredByAnother(CCharEntity* PMaster, const CBattleEntity* PTarget, CSpell* PSpell) -> bool
{
    if (PMaster == nullptr || PSpell == nullptr)
    {
        return false;
    }

    bool covered = false;
    // clang-format off
    PMaster->ForPartyWithTrusts([&](const CBattleEntity* PMember)
    {
        if (covered || !IsCompanionCaster(PMember) || !PMember->PAI->IsCurrentState<CMagicState>())
        {
            return;
        }

        auto* PState = static_cast<CMagicState*>(PMember->PAI->GetCurrentState());
        auto* PCast  = PState->GetSpell();
        if (PCast == nullptr)
        {
            return;
        }

        const bool sameTarget = PTarget != nullptr && PTarget == PState->target().resolve();
        covered = (PSpell->isBuff() && trust::castgate::BuffWaits(GateOf(PSpell), GateOf(PCast), sameTarget)) ||
                  (PSpell->isDebuff() && trust::castgate::DebuffWaits(GateOf(PSpell), GateOf(PCast), sameTarget)) ||
                  (PSpell->isCure() && sameTarget && PTarget->GetHPP() > 50);
    });
    // clang-format on
    return covered;
}

auto AnotherCasts(CCharEntity* PMaster, const CBattleEntity* POwner, const xi::SpellFamily family) -> bool
{
    if (PMaster == nullptr)
    {
        return false;
    }

    bool casts = false;
    // clang-format off
    PMaster->ForPartyWithTrusts([&](const CBattleEntity* PMember)
    {
        if (casts || PMember == POwner || !IsCompanionCaster(PMember) || !PMember->PAI->IsCurrentState<CMagicState>())
        {
            return;
        }

        auto* PCast = static_cast<CMagicState*>(PMember->PAI->GetCurrentState())->GetSpell();
        casts       = PCast != nullptr && PCast->getSpellFamily() == family;
    });
    // clang-format on
    return casts;
}

// (moved here unchanged from CTrustController::Cast, 2026-12-05: POwner is any battle entity, PMaster and squadRules are given)
auto Aim(CBattleEntity* POwner, CCharEntity* PMaster, const EntityId& target, CSpell* PSpell, const bool squadRules) -> std::optional<EntityId>
{
    const auto validTargets = PSpell->getValidTarget();
    const bool songOnSelf   = PSpell->getSpellGroup() == xi::SpellGroup::Song && (validTargets & xi::TargetType::Self) != xi::TargetType::None &&
                              (validTargets & xi::TargetType::Enemy) == xi::TargetType::None && PSpell->getAOE() != xi::SpellAoe::None &&
                              !POwner->StatusEffectContainer->HasStatusEffect(xi::StatusEffect::Pianissimo);
    auto       castTarget   = (validTargets == xi::TargetType::Self || songOnSelf) ? EntityId(POwner) : target;

    // XI: Forever Offline (2026-12-04, Discord Hyperion, squad_spell_target.h): a squad mate's enemy-only spell aimed at itself or
    // a party member ("Self: MP >= 50% -> Best nuke") goes to its own enemy; with none it is not cast. Before, it hit the mate.
    if (squadRules)
    {
        const auto  friendly  = xi::TargetType::Self | xi::TargetType::Player | xi::TargetType::PlayerParty | xi::TargetType::PlayerAlliance | xi::TargetType::Npc;
        const bool  enemyOnly = (validTargets & xi::TargetType::Enemy) != xi::TargetType::None && (validTargets & friendly) == xi::TargetType::None;
        const auto* PAimed    = castTarget.resolve<CBattleEntity>();
        auto*       PFoe      = POwner->GetBattleTarget();
        const bool  hasFoe    = PFoe != nullptr && PFoe->allegiance == xi::Allegiance::Mob && PFoe->isAlive();
        switch (squad::spelltarget::ForEnemyOnly(enemyOnly, PAimed != nullptr && PAimed->allegiance == xi::Allegiance::Mob, hasFoe))
        {
            case squad::spelltarget::Aim::ToEnemy:
                castTarget = EntityId(PFoe);
                break;
            case squad::spelltarget::Aim::Refuse:
                return std::nullopt;
            case squad::spelltarget::Aim::Keep:
                break;
        }
    }

    if (CoveredByAnother(PMaster, castTarget.resolve<CBattleEntity>(), PSpell))
    {
        return std::nullopt;
    }

    return castTarget;
}

} // namespace gambits::castpolicy
