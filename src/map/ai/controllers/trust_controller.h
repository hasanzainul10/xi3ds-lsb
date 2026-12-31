/*
===========================================================================

  Copyright (c) 2018 Darkstar Dev Teams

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

#include "common/macros.h"
#include <memory>

#include "mob_controller.h"
#include "trust_hold.h"

#include "ai/helpers/squad_follow.h"

#include <vector>

class CCharEntity;
class CTrustEntity;
class CSpell;
class CBattleEntity;

namespace gambits
{

class CGambitsContainer;

}

class CTrustController : public CMobController
{
public:
    CTrustController(CCharEntity*, CTrustEntity*);
    ~CTrustController() override;

    DISALLOW_COPY_AND_MOVE(CTrustController);

    auto Tick(timer::time_point) -> Task<void> override;
    void Despawn() override;
    auto Ability(EntityId target, uint16 abilityid) -> bool override;
    auto Cast(EntityId target, xi::Spell spellid) -> bool override;
    auto RangedAttack(EntityId target) -> bool override;
    // XI: Forever Offline (F12): every squad weapon skill (TryTrustSkill and the SA/TA closer) starts here: a squad mate's
    // WS gear set goes on first, and comes off again at once when the start is refused
    auto WeaponSkill(EntityId target, uint16 wsid) -> bool override;

    // 1.5: melee trusts used to path around at 3.0 yalms from the mob's centre and
    // then stop there, which is outside real hit range on anything larger than a
    // small mob - the swings simply missed. 1.5 keeps them inside attack range.
    static constexpr float RoamDistance    = { 1.5f };
    static constexpr float SpawnDistance   = { 3.0f };
    static constexpr float CastingDistance = { 15.0f };
    static constexpr float WarpDistance    = { 30.0f };
    // (2026-12-05) a squad mate walking to a spot further than this is out of place (CGambitsContainer::OutOfPlace)
    static constexpr float OutOfPlaceYalms = { 3.0f };

    auto GetTopEnmity() const -> CBattleEntity*;
    auto GetPartyPosition() const -> uint8;

    // FFXI Offline squad (B1, F2): the monsters fighting PMaster's party within radius of anchor, nearest first (squad_threat.h)
    static auto PartyFoes(CCharEntity* PMaster, const position_t& anchor, float radius) -> std::vector<CBattleEntity*>;
    static constexpr float CampFightReach = { 20.0f }; // = CampFightRadius in trust_controller.cpp (squad.lua ATTACK_CAMP_REACH)

    // FFXI Offline squad (B5): true while this mate cannot get closer to the one it follows (squad_follow.h)
    auto IsStuck() const -> bool
    {
        return m_Follow.Stuck();
    }

    // XI: Forever Offline: a script can hold the stock engage / weapon skill decisions (trust_hold.h). true while the hold for
    // this bit (trust_hold::HoldEngage, HoldWeaponSkill) is on and its script keeps renewing it.
    auto ScriptHolds(uint32 bit) -> bool;

    std::unique_ptr<gambits::CGambitsContainer> m_GambitsContainer;

protected:
    auto DoCombatTick(timer::time_point tick) -> Task<void> override;
    auto DoRoamTick(timer::time_point tick) -> Task<void> override;

private:
    auto DoNonCombatTick(timer::time_point tick) -> Task<void>;
    auto DoCampPullTick(timer::time_point tick, const position_t& camp) -> Task<void>; // FFXI Offline squad camp
    void CampHold(const position_t& camp);
    void RingHold(CCharEntity* PMaster); // XI: Forever Offline (2026-11-30): the idle ring (squad_ring.h)
    auto EngageDelayPassed(const CBattleEntity* PTarget) -> bool; // FFXI Offline squad: per-mate engage delay
    auto OrderedTarget() -> CBattleEntity*;                       // FFXI Offline squad: !squad attack (the player's SQUAD_ATTACK_* local vars)
    auto FightOnTarget() -> CBattleEntity*;                       // (2026-11-30) !squad fighton: the party's fight while the player is sheathed
    void Declump(const CCharEntity* PMaster, const CBattleEntity* PTarget) const;
    void PathOutToDistance(const CBattleEntity* PTarget, float amount);
    // FFXI Offline squad: the position the player chose for this mate (local var SQUAD_POSITION, squad_position.h).
    // Heads for its spot behind the enemy (or the TA partner spot) when that is due; true while it is on its way there,
    // so the usual distance keeping waits. `melee`: a melee mate; `radius`: its distance from the enemy.
    auto PositionTick(CCharEntity* PMaster, CBattleEntity* PTarget, bool melee, float radius) -> bool;
    auto UsesPosition() const -> bool; // a position other than Normal is chosen
    bool m_PositionPlaced = false;     // this tick the mate has a spot of its own (no sidestepping then)

    // FFXI Offline squad (B5): walk toward goal, stopping `want` short; far away a throttled navmesh path, no path: the wall-safe step
    // nearBand: closer than this, exactly the old behaviour (a path every tick, else the step); step: walk the far path this tick
    void CatchUp(const position_t& goal, float want, float nearBand, bool step);
    // FFXI Offline squad (B5): the one this mate follows out of a fight, the player when the mate in front is lost or stuck
    auto FollowAnchor(CCharEntity* PMaster, uint8 partyPos, bool gather) -> CBattleEntity*;
    int64_t                 m_FollowRepathMs = 0; // (B5) when this mate last asked for a far path (squad_follow.h CatchUp)
    squad::follow::Progress m_Follow;
    // FFXI Offline squad (B1): a monster fighting the party at the camp (PartyFoes), or nullptr
    auto CampThreat(const position_t& camp) -> CBattleEntity*;

    timer::time_point m_LastRepositionTime;
    timer::time_point m_LastAttackedTime{}; // XI: Forever Offline (2026-12-10): the last tick a monster had this squad mate as its target (PathOutToDistance)
    uint8             m_failedRepositionAttempts;
    bool              m_InTransit;

    timer::time_point m_SpawnTime;
    timer::time_point m_CombatEndTime;
    timer::time_point m_LastHealTickTime;

    timer::time_point m_LastRangedAttackTime;
    timer::time_point m_CampRepath; // FFXI Offline squad camp: last re-path towards the camp spot or the pull target
    timer::time_point m_CampPullTry; // FFXI Offline squad camp: the puller's last pull spell or ranged shot
    uint32            m_EngageWaitTarget = 0; // FFXI Offline squad: the monster this mate is waiting to engage (engage delay)
    timer::time_point m_EngageWaitSince;      // ...and since when
    trust_hold::State m_ScriptHold;           // XI: Forever Offline: the script hold, one state for both bits (trust_hold.h)

    // XI: Forever Offline (2026-12-03, Discord Y'shtola): where the player last stood still, and since when (MasterStill)
    position_t        m_MasterStillPos{};
    timer::time_point m_MasterStillSince{};
    auto              MasterStill(const CBattleEntity* PMaster) -> bool; // stood (within 1 yalm) for MasterStillSecs

    // FFXI Offline squad (2026-11-22): an area spell cast on oneself (Protectra, Shellra, the Bar spells) is held back
    // until its caster has stepped within reach of the player; see Cast and StepInTick
    xi::Spell           m_StepInSpell   = xi::Spell::None; // the spell that is waiting
    timer::time_point m_StepInSince;                   // ...since when (it is cast anyway after a few seconds)
    bool              m_StepInCasting = false;         // StepInTick is casting it now: do not hold it back again
    auto StepInRadius(const CSpell* PSpell, const CBattleEntity* PTarget) const -> float;
    auto AreaSpellCovers(float radius) const -> bool;
    auto StepInTick() -> bool;

    // XI: Forever Offline (B9, 2026-11-27): a single-target spell asked for in party chat on someone out of its reach (a Raise
    // on a body), out of a fight: the mate walks in and casts (squad_cast_approach.h). One at a time.
    xi::Spell           m_ApproachSpell = xi::Spell::None;
    EntityId          m_ApproachTarget{};
    timer::time_point m_ApproachSince;
    auto ApproachTick() -> bool;

public:
    // true while an area spell waits for its caster to step in (a spell asked for in party chat counts as started)
    auto IsSteppingIn() const -> bool
    {
        return m_StepInSpell != xi::Spell::None;
    }

    // (B9) start walking toward `target` to cast `spellid` on it; false when another one is under way
    auto StartApproach(const EntityId& target, xi::Spell spellid) -> bool;
    auto IsApproaching() const -> bool
    {
        return m_ApproachSpell != xi::Spell::None;
    }

    // (B9 / B11) the outcome of a deferred chat cast, on this mate's local vars (squad_cast_approach.h Var*)
    void DeferResult(xi::Spell spellid, uint8 state, uint8 why);
};
