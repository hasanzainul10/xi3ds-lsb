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

#include "common/cbasetypes.h"
#include "common/timer.h"
#include "data/enums/mob_skill.h" // (2026-12-10) the Phoenix update types mob skill and spell ids
#include "data/enums/spell.h"
#include "entities/entity_id.h"

#include <memory>
#include <optional>

class CAbility;
class CSpell;
class CBaseEntity;
class CBattleEntity;
class CCharEntity;
class CMobSpellContainer;
class CTrustEntity;

// XI: Forever Offline (unified gambits): the gambit engine (CGambitsContainer) decides which action its owner takes; a host
// tells it who the owner answers to, which spells it has, and performs the action. One engine, one host per kind of owner:
//   TrustHost: a trust or squad mate, exactly the expressions the engine used before (CTrustController, the mob spell list)
//   CharHost:  a character (a bot player in a real player's party, or the player), through CPlayerController
// The engine's rule logic is the same for both, so a rule behaves the same on a squad mate and on a bot.
namespace gambits
{

class CGambitsContainer;

class IGambitsHost
{
public:
    virtual ~IGambitsHost() = default;

    // the actions, as the owner's controller performs them; true when the action started
    virtual auto Cast(EntityId target, xi::Spell spellid) -> bool                                             = 0;
    virtual auto Ability(EntityId target, uint16 abilityid) -> bool                                         = 0;
    virtual auto RangedAttack(EntityId target) -> bool                                                      = 0;
    virtual auto WeaponSkill(EntityId target, uint16 wsid) -> bool                                          = 0;
    virtual auto MobSkill(EntityId target, xi::MobSkill skillid, std::optional<timer::duration> castTime) -> bool = 0;

    // the one at the top of the enmity list of the monster this owner fights (or its leader fights)
    virtual auto GetTopEnmity() const -> CBattleEntity* = 0;
    // a small number that staggers the owners of one party (100 ms each), so they do not all decide on the same tick
    virtual auto GetPartyPosition() const -> uint8 = 0;
    // a script holds a stock decision (trust_hold.h bits)
    virtual auto ScriptHolds(uint32 bit) -> bool = 0;
    // the real player this owner answers to: a trust's master; for a character, the real player of its party (or itself)
    virtual auto Master() const -> CCharEntity* = 0;
    // the spells the owner can cast now (a mob spell list; for a character, the spells it learned and may cast at its level)
    virtual auto Spells() -> CMobSpellContainer* = 0;
    // the ability's recast is running (by ability id, as the engine names abilities)
    virtual auto HasAbilityRecast(uint16 abilityId) const -> bool = 0;
    // the ability cannot be used yet because of a recast (shared groups and charges included where the owner has them)
    virtual auto IsAbilityOnRecast(CAbility* PAbility) const -> bool = 0;
    // the owner walks a path now (an animation rule waits)
    virtual auto IsFollowingPath() const -> bool = 0;
    // the squad's rules apply to this owner (reach, the TP rule hold, camp ...): a squad mate, or a character run by the engine
    virtual auto SquadRules() const -> bool = 0;

    // called at the start of each engine tick (a character refreshes its spell list and weapon skills here)
    virtual void BeginTick(CGambitsContainer& /* container */)
    {
    }

    // XI: Forever Offline (2026-12-06, parity audit gap 5) how far away a party member may be for a rule whose spell spreads
    // from its caster (Protectra, Shellra) when the caster walks in before it casts: 0 = only members inside the spell's own
    // radius (a squad mate: its trust controller steps in for the player and the mates already in reach, as before)
    virtual auto AreaStepInReach() const -> float
    {
        return 0.0f;
    }

    // XI: Forever Offline (2026-12-13) a Raise rule (G_TARGET::PARTY_FALLEN): how far away a fallen member may be when the owner
    // can walk to it, 0 = it does not walk (a trust; the player's own character is never moved)
    virtual auto FallenWalkReach() const -> float
    {
        return 0.0f;
    }

    // ... and start, or go on with, that walk for this spell. False when the spell could not be cast there either (MP, recast,
    // silenced ...) or the walk was given up.
    // XI: Forever Offline (2026-12-17, the owner: "the chosen range stands, but to cast a spell that would not reach it steps in") how much
    // further than its spells reach this member may walk for a cast on one target, 0 = it does not; and whether the cast just
    // refused is being walked to (the rules after it wait, as after a cast)
    // (2026-12-19, the owner: "mates should be able to step in when a spell or an ability does not reach") abilities too, and one that fights
    // up close: helps = it is for a member, or puts a monster to sleep; only for those does that one leave its monster
    // PTarget: who it is for, when that is known (one at a camp does not walk out of it)
    virtual auto CastWalkReach(bool /* helps */, const CBattleEntity* /* PTarget */ = nullptr) const -> float
    {
        return 0.0f;
    }

    // XI: Forever Offline (2026-12-26) the cast just refused is an area spell the owner now walks in for: said once, to the rule that asked first
    virtual auto StartedStepIn() -> bool
    {
        return false;
    }

    virtual auto WalkingToCast() -> bool
    {
        return false;
    }

    virtual auto WalkToFallen(CBattleEntity* /* PTarget */, xi::Spell /* spellid */) -> bool
    {
        return false;
    }
};

// is this a spell that puts its target to sleep (Sleep, Sleepga, the Lullabies, Repose)?
auto PutsToSleep(CSpell* PSpell) -> bool;

// a trace line for each action the engine asks a host for, while the owner's local var GAMBIT_TRACE is not 0 (squad mates and
// characters alike: compare a rule on both). kind: "ma", "ja", "ws", "ra", "ms"; ok: the action started
void Trace(const CBattleEntity* POwner, const char* kind, uint32 id, EntityId target, bool ok);
// with GAMBIT_TRACE 2 or more: an action a host turned down before trying it, and why (a character's pre-checks)
void TraceRefusal(const CBattleEntity* POwner, const char* kind, uint32 id, EntityId target, const char* why);

// the host of a trust or squad mate: forwards to its CTrustController, reads its mob spell container (behaviour unchanged)
auto MakeTrustHost(CTrustEntity* PTrust) -> std::unique_ptr<IGambitsHost>;

// the gambit engine of an entity: a trust's, or a character's while the engine runs it (CGambitCharController); else nullptr
auto ContainerOf(CBaseEntity* PEntity) -> CGambitsContainer*;

} // namespace gambits
