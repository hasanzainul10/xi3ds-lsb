/*
===========================================================================

  Copyright (c) 2025 LandSandBoat Dev Teams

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
#include "common/types/maybe.h"

#include <array>
#include <vector>

// Update xi.treasurePool accordingly when making changes
enum class TreasurePoolType : uint8
{
    Solo     = 1,
    Party    = 6,
    Alliance = 18,
    Zone     = 128
};

#define TREASUREPOOL_SIZE 10

// characters get a new TreasurePool when moving between zones
class CCharEntity;
class CBaseEntity;
class CMobEntity;

struct LotInfo
{
    uint16       lot;
    CCharEntity* member;

    LotInfo()
    : lot(0)
    , member(nullptr)
    {
    }
};

struct TreasurePoolItem
{
    uint16                   ID;
    uint8                    SlotID;
    Maybe<timer::time_point> TimeStamp; // unset is treated as infinitely old, so the next check drops the item

    std::vector<LotInfo> Lotters;

    TreasurePoolItem()
    : ID(0)
    , SlotID(0)
    {
    }
};

class CTreasurePool
{
public:
    CTreasurePool(TreasurePoolType PoolType);

    auto getPoolType() const -> TreasurePoolType;

    auto addItem(uint16 ItemID, CBaseEntity*) -> uint8;
    void lotItem(CCharEntity* PChar, uint8 SlotID, uint16 Lot);
    void passItem(CCharEntity* PChar, uint8 SlotID);
    auto hasLottedItem(CCharEntity* PChar, uint8 SlotID) -> bool;
    auto hasPassedItem(CCharEntity* PChar, uint8 SlotID) -> bool;
    auto getItems() const -> const std::array<TreasurePoolItem, TREASUREPOOL_SIZE>&;
    auto itemCount() const -> uint8;

    void addMember(CCharEntity* PChar);
    void delMember(CCharEntity* PChar);
    auto getMembers() const -> const std::vector<CCharEntity*>&;
    auto isMember(const CCharEntity* PChar) -> bool;
    auto memberCount() const -> size_t;

    void updatePool(CCharEntity* PChar);
    void flush();

    void checkItems(timer::time_point);

    void treasureWon(CCharEntity* winner, uint8 SlotID);
    void treasureError(CCharEntity* winner, uint8 SlotID);
    void treasureLost(uint8 SlotID);

private:
    timer::time_point m_Tick;
    uint8             m_count;

    TreasurePoolType m_TreasurePoolType;

    void checkTreasureItem(timer::time_point tick, uint8 SlotID);
    auto allDecided(uint8 SlotID) const -> bool; // XI: Forever Offline (2026-12-15, Discord Syfin): see noshare below
    auto noshareMayTake(uint8 SlotID) const -> bool; // XI: Forever Offline (2026-12-18, Discord Jaymz): a Rare nobody else can hold

    std::array<TreasurePoolItem, TREASUREPOOL_SIZE> m_PoolItems;
    std::vector<CCharEntity*>                       m_Members;
};

// XI: Forever Offline (2026-12-15, Discord Syfin): the characters that never get a drop from a treasure pool, as a trust
// never did: no lot of theirs counts (a lot is taken as a pass), the draw among those who did not pass skips them, and
// they count as having passed, so an item does not wait for them. Kept by character id in the map server's memory, so a
// change of area keeps it; set by modules/custom/cpp/v2_body.cpp (V2BodyNoShare) for a squad mate's body that is called
// out with "Gil and drops" on. With its owner's bag full, a drop nobody else can take is lost, as with a Classic mate.
namespace noshare
{

void Set(uint32 charId, bool on);
auto Has(uint32 charId) -> bool;

} // namespace noshare

// XI: Forever Offline (2026-12-18): a place drops can go to instead of the inventory, for a member who asked for it (the
// XITrove module: modules/custom/cpp/xitrove.cpp; without it nothing here does anything). It is asked only for the
// member the item goes to, after the lots, the passes and the Rare rule, so who gets a drop never changes by it.
//   Wants: would this item go there for this member now? (then a full inventory does not stop the member)
//   Take:  put one there. false = nothing was stored, and the item goes to the inventory as always.
namespace dropstore
{

using Fn = auto (*)(CCharEntity* PChar, uint16 itemId) -> bool;

void Set(Fn wants, Fn take);
auto Wants(CCharEntity* PChar, uint16 itemId) -> bool;
auto Take(CCharEntity* PChar, uint16 itemId) -> bool;

} // namespace dropstore
