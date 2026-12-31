/*
===========================================================================

  XI: Forever Offline: position-free Sneak Attack, Trick Attack and Cover for squad mates.

  A squad mate cannot be placed by hand, so the three job abilities that depend on where their user stands are decided
  without the position when their user is a squad mate (setting main.SQUAD_POSITION_FREE_ABILITIES, on by default):

    Sneak Attack  - counts as "behind" the enemy, wherever the mate stands.
    Trick Attack  - the enmity goes to a party member chosen by role, not to the one standing in line (PickTrickAttackTarget).
    Cover         - the Paladin covers its Cover target while it is near the enemy, not only when it stands in line (CoverInReach).

  Players and ordinary trusts keep the positional rules. This header holds the pure decisions (no engine types), so they
  are tested on their own (src/test/tests/squad_position_free_tests.cpp); battleutils.cpp feeds them from the entities.

===========================================================================
*/

#pragma once

#include <cstdint>
#include <span>

namespace squad::position_free
{

// How near the enemy (yalms) a Trick Attack receiver or a covering Paladin must be. Generous on purpose: the point is
// that the mates need not be placed, not that the ability reaches across the zone.
inline constexpr float Reach = 20.0f;

// A party member that can take Trick Attack's enmity: the same "tank" as the Gambits target "Tank"
// (gambits_container.cpp): the party role the squad set (local var SQUAD_ROLE, 1 = tank), or, without one (0), a Paladin
// or Rune Fencer by main job.
// (2026-12-01) the stored role may also hold several roles (16 + mask, squad_party_role.h: bit 1 = tank; 16 alone = by job)
inline auto IsTank(uint32_t squadRole, bool mainJobPaladinOrRuneFencer) -> bool
{
    if (squadRole == 0 || squadRole == 16)
    {
        return mainJobPaladinOrRuneFencer;
    }

    // The fifth role (Healer) adds bit 16 to the stored mask, including Tank + Healer (33).
    if (squadRole > 16 && squadRole <= 47)
    {
        return ((squadRole - 16) & 1u) != 0;
    }

    return squadRole == 1;
}

struct TrickAttackCandidate
{
    uint32_t id{};               // entity id
    bool     alive{};            // dead members never receive it
    bool     sameZone{};         // same zone as the Thief
    float    distanceToEnemy{};  // yalms
    bool     tank{};             // IsTank(...)
    bool     enemysTarget{};     // the enemy is attacking this member now
    int64_t  enmity{};           // the enemy's CE + VE on this member (0 when it has none)
};

// Index of the member who receives Trick Attack's enmity, or -1 for none (the Thief keeps it, as without a receiver).
//   1. a tank (the enemy's target first, then the most enmity, then the nearest);
//   2. otherwise the member the enemy attacks now;
//   3. otherwise the member with the most enmity (above 0).
// Never the Thief itself; only living members in the same zone within Reach of the enemy.
inline auto PickTrickAttackTarget(std::span<const TrickAttackCandidate> members, uint32_t thiefId) -> int
{
    auto usable = [&](const TrickAttackCandidate& c)
    {
        return c.id != thiefId && c.alive && c.sameZone && c.distanceToEnemy <= Reach;
    };

    // a better receiver among equals: the enemy's target, then more enmity, then nearer, then the lower id (stable)
    auto better = [](const TrickAttackCandidate& a, const TrickAttackCandidate& b)
    {
        if (a.enemysTarget != b.enemysTarget)
        {
            return a.enemysTarget;
        }
        if (a.enmity != b.enmity)
        {
            return a.enmity > b.enmity;
        }
        if (a.distanceToEnemy != b.distanceToEnemy)
        {
            return a.distanceToEnemy < b.distanceToEnemy;
        }
        return a.id < b.id;
    };

    int bestTank   = -1;
    int target     = -1;
    int mostEnmity = -1;
    for (int i = 0; i < static_cast<int>(members.size()); ++i)
    {
        const auto& c = members[i];
        if (!usable(c))
        {
            continue;
        }
        if (c.tank && (bestTank < 0 || better(c, members[bestTank])))
        {
            bestTank = i;
        }
        if (c.enemysTarget && target < 0)
        {
            target = i;
        }
        if (c.enmity > 0 && (mostEnmity < 0 || better(c, members[mostEnmity])))
        {
            mostEnmity = i;
        }
    }

    if (bestTank >= 0)
    {
        return bestTank;
    }
    if (target >= 0)
    {
        return target;
    }
    return mostEnmity;
}

// Cover by a squad mate Paladin: it takes the hits meant for its Cover target while it is alive, in the enemy's zone and
// within Reach of the enemy. Where it stands relative to the target no longer matters.
inline auto CoverInReach(bool coverUserAlive, bool sameZone, float coverUserDistanceToEnemy) -> bool
{
    return coverUserAlive && sameZone && coverUserDistanceToEnemy <= Reach;
}

} // namespace squad::position_free
