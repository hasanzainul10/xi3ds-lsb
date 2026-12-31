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

#include "common/logging.h"
#include "common/timer.h"
#include "roe.h"

#include "packets/s2c/0x0d2_trophy_list.h"
#include "packets/s2c/0x0d3_trophy_solution.h"

#include "item_container.h"
#include "items/transactions/item_claim.h"
#include "treasure_pool.h"
#include "utils/charutils.h"
#include "utils/itemutils.h"

#include <unordered_set>

static constexpr timer::duration treasure_checktime = 3s;
static constexpr timer::duration treasure_livetime  = 5min;

CTreasurePool::CTreasurePool(const TreasurePoolType PoolType)
: m_count(0)
, m_TreasurePoolType(PoolType)
{
    for (uint8 i = 0; i < TREASUREPOOL_SIZE; ++i)
    {
        m_PoolItems[i].ID     = 0;
        m_PoolItems[i].SlotID = i;
    }

    m_Members.reserve(static_cast<std::size_t>(PoolType));
}

auto CTreasurePool::getPoolType() const -> TreasurePoolType
{
    return m_TreasurePoolType;
}

auto CTreasurePool::getItems() const -> const std::array<TreasurePoolItem, TREASUREPOOL_SIZE>&
{
    return m_PoolItems;
}

auto CTreasurePool::itemCount() const -> uint8
{
    return m_count;
}

auto CTreasurePool::getMembers() const -> const std::vector<CCharEntity*>&
{
    return m_Members;
}

auto CTreasurePool::memberCount() const -> size_t
{
    return m_Members.size();
}

auto CTreasurePool::isMember(const CCharEntity* PChar) -> bool
{
    return std::ranges::contains(m_Members, PChar);
}

void CTreasurePool::addMember(CCharEntity* PChar)
{
    if (PChar == nullptr || PChar->PTreasurePool != this)
    {
        ShowWarning("CTreasurePool::AddMember() - PChar was null, or PTreasurePool mismatched.");
        return;
    }

    if (std::ranges::contains(m_Members, PChar))
    {
        ShowWarning("CTreasurePool::AddMember() - PChar was already in the members list!");
        return;
    }

    m_Members.emplace_back(PChar);

    if (m_TreasurePoolType == TreasurePoolType::Solo && PChar->PParty)
    {
        m_TreasurePoolType = TreasurePoolType::Party;
    }
    else if (m_TreasurePoolType == TreasurePoolType::Party && PChar->PParty && PChar->PParty->m_PAlliance)
    {
        m_TreasurePoolType = TreasurePoolType::Alliance;
    }

    updatePool(PChar);
}

void CTreasurePool::delMember(CCharEntity* PChar)
{
    if (PChar == nullptr || PChar->PTreasurePool != this)
    {
        ShowWarning("CTreasurePool::DelMember() - PChar was null, or PTreasurePool mismatched.");
        return;
    }

    // if(m_TreasurePoolType != TREASUREPOOL_ZONE)
    // Zone drops e.g. Dynamis DO NOT remove previous lot info. Everything else does.
    // ^ TODO: verify what happens when a winner leaves zone
    for (int i = 0; i < 10; i++)
    {
        std::erase_if(m_PoolItems[i].Lotters,
                      [PChar](const LotInfo& info)
                      {
                          return PChar->id == info.member->id;
                      });
    }

    auto memberToDelete = std::ranges::find(m_Members, PChar);
    if (memberToDelete != m_Members.end())
    {
        PChar->PTreasurePool = nullptr;
        m_Members.erase(memberToDelete);
    }

    if ((m_TreasurePoolType == TreasurePoolType::Party || m_TreasurePoolType == TreasurePoolType::Alliance) && memberCount() == 1)
    {
        m_TreasurePoolType = TreasurePoolType::Solo;
    }

    if (m_TreasurePoolType != TreasurePoolType::Zone && memberCount() == 0)
    {
        // TODO: This entire system needs rewriting to both:
        //     : - Make it stable
        //     : - Get rid of `delete this` and manage memory nicely
        delete this; // cpp.sh allow
        return;
    }
}

/************************************************************************
 *                                                                       *
 *  Adding an item to treasure pool. Returns item count in pool.         *
 *                                                                       *
 ************************************************************************/

auto CTreasurePool::addItem(uint16 ItemID, CBaseEntity* PEntity) -> uint8
{
    uint8                    SlotID     = 0;
    uint8                    FreeSlotID = -1;
    Maybe<timer::time_point> oldest     = timer::time_point::max();
    const CItem*             PNewItem   = xi::items::lookup(ItemID);

    if (!PNewItem)
    {
        return m_count; // no change
    }

    // Check if everyone in the treasure pool already has this item
    // Some items do not honor this check and will be added to the party pool regardless
    const bool skipRareCheck = m_TreasurePoolType != TreasurePoolType::Solo && PNewItem->hasFlag(xi::ItemFlag::NoRareCheck);
    if (PNewItem->hasFlag(xi::ItemFlag::Rare) && !skipRareCheck)
    {
        bool doesNotHaveRareItem = false;

        for (const auto& member : m_Members)
        {
            // Someone doesn't have the rare item
            if (!charutils::HasItem(member, PNewItem->getID()))
            {
                doesNotHaveRareItem = true;
                break;
            }
        }

        // If everyone has this rare item, don't add it to the pool
        if (!doesNotHaveRareItem)
        {
            return m_count; // no change
        }
    }

    for (SlotID = 0; SlotID < 10; ++SlotID)
    {
        if (m_PoolItems[SlotID].ID == 0)
        {
            FreeSlotID = SlotID;
            break;
        }
    }

    if (FreeSlotID > TREASUREPOOL_SIZE)
    {
        // find the oldest non-rare and non-ex item
        for (SlotID = 0; SlotID < 10; ++SlotID)
        {
            const CItem* PItem = xi::items::lookup(m_PoolItems[SlotID].ID);
            if (PItem != nullptr && !PItem->hasFlag(xi::ItemFlag::Rare | xi::ItemFlag::Exclusive) && m_PoolItems[SlotID].TimeStamp < oldest)
            {
                FreeSlotID = SlotID;
                oldest     = m_PoolItems[SlotID].TimeStamp;
            }
        }
        if (FreeSlotID > TREASUREPOOL_SIZE)
        {
            // find the oldest non-ex item
            for (SlotID = 0; SlotID < 10; ++SlotID)
            {
                const CItem* PItem = xi::items::lookup(m_PoolItems[SlotID].ID);
                if (PItem != nullptr && !PItem->hasFlag(xi::ItemFlag::Exclusive) && m_PoolItems[SlotID].TimeStamp < oldest)
                {
                    FreeSlotID = SlotID;
                    oldest     = m_PoolItems[SlotID].TimeStamp;
                }
            }

            if (FreeSlotID > TREASUREPOOL_SIZE)
            {
                // find the oldest item
                for (SlotID = 0; SlotID < 10; ++SlotID)
                {
                    if (m_PoolItems[SlotID].TimeStamp < oldest)
                    {
                        FreeSlotID = SlotID;
                        oldest     = m_PoolItems[SlotID].TimeStamp;
                    }
                }

                if (FreeSlotID > TREASUREPOOL_SIZE)
                {
                    // default fallback
                    FreeSlotID = 0;
                }
            }
        }
    }

    if (SlotID == 10)
    {
        m_PoolItems[FreeSlotID].TimeStamp = std::nullopt;
        checkTreasureItem(timer::now(), FreeSlotID);
    }

    m_count++;
    m_PoolItems[FreeSlotID].ID        = ItemID;
    m_PoolItems[FreeSlotID].TimeStamp = timer::now() - treasure_checktime;

    for (const auto& member : m_Members)
    {
        // Issue RoE event for loot item and issue treasure pool packet
        roeutils::event(ROE_EVENT::ROE_LOOTITEM, member, RoeDatagram("itemid", m_PoolItems[FreeSlotID].ID));
        member->pushPacket<GP_SERV_COMMAND_TROPHY_LIST>(&m_PoolItems[FreeSlotID], PEntity, false);
    }

    if (memberCount() == 1)
    {
        checkTreasureItem(timer::now(), FreeSlotID);
    }

    return m_count;
}

void CTreasurePool::updatePool(CCharEntity* PChar)
{
    if (PChar == nullptr || PChar->PTreasurePool != this)
    {
        ShowWarning("CTreasurePool::UpdatePool() - PChar was null, or PTreasurePool mismatched.");
        return;
    }

    if (PChar->status != xi::Status::Disappear)
    {
        for (auto& m_PoolItem : m_PoolItems)
        {
            PChar->pushPacket<GP_SERV_COMMAND_TROPHY_LIST>(&m_PoolItem, nullptr, true);
        }
    }
}

void CTreasurePool::flush()
{
    if (m_count != 0)
    {
        const auto tick = timer::now() + treasure_checktime + 1s;

        for (uint8 i = 0; i < TREASUREPOOL_SIZE; ++i)
        {
            checkTreasureItem(tick, i);
        }
    }
}

/************************************************************************
 *                                                                       *
 *  Character refuses/votes for item in treasure pool                    *
 *                                                                       *
 ************************************************************************/

void CTreasurePool::lotItem(CCharEntity* PChar, uint8 SlotID, uint16 Lot)
{
    if (PChar == nullptr || PChar->PTreasurePool != this)
    {
        ShowWarning("CTreasurePool::LotItem() - PChar was null, or PTreasurePool mismatched.");
        return;
    }

    if (SlotID >= TREASUREPOOL_SIZE)
    {
        return;
    }

    // XI: Forever Offline (2026-12-15, Discord Syfin): a character that never gets a drop (noshare) passes instead
    // (2026-12-18, Discord Jaymz "auto loot passes rares you have") unless the item is a Rare every other member already
    // holds: nobody else can take it then, and it was thrown away (a key, a spell scroll)
    if (noshare::Has(PChar->id) && !noshareMayTake(SlotID))
    {
        passItem(PChar, SlotID);
        return;
    }

    const CItem* PItem = xi::items::lookup(m_PoolItems[SlotID].ID);
    if (PItem == nullptr)
    {
        ShowWarning(fmt::format("Player {} is trying to lot on an item that doesn't exist (PItem was nullptr) (Packet injection?)!", PChar->getName()).c_str());
        return;
    }

    // Cannot lot if player's inventory is full
    // XI: Forever Offline (2026-12-18): unless the item goes to the player's trove (dropstore)
    if (PChar->getStorage(xi::Container::Inventory)->GetFreeSlotsCount() == 0 && !dropstore::Wants(PChar, m_PoolItems[SlotID].ID))
    {
        return;
    }

    // Cannot lot if item is RARE and player already has it
    if (PItem->hasFlag(xi::ItemFlag::Rare) && charutils::HasItem(PChar, m_PoolItems[SlotID].ID))
    {
        return;
    }

    LotInfo li;
    li.lot    = Lot;
    li.member = PChar;

    m_PoolItems[SlotID].Lotters.emplace_back(li);

    // Find the highest lotter
    CCharEntity* highestLotter = nullptr;
    uint16       highestLot    = 0;
    for (const LotInfo& lotInfo : m_PoolItems[SlotID].Lotters)
    {
        if (lotInfo.lot > highestLot)
        {
            highestLotter = lotInfo.member;
            highestLot    = lotInfo.lot;
        }
    }

    // Player lots Item for XXX message
    for (const auto& member : m_Members)
    {
        member->pushPacket<GP_SERV_COMMAND_TROPHY_SOLUTION>(highestLotter, highestLot, PChar, SlotID, Lot);
    }

    // if all lotters have lotted, evaluate immediately.
    // XI: Forever Offline (2026-12-15, Discord Syfin): a noshare member counts as having passed (allDecided)
    if (allDecided(SlotID))
    {
        checkTreasureItem(m_Tick, SlotID);
    }
}

void CTreasurePool::passItem(CCharEntity* PChar, uint8 SlotID)
{
    if (PChar == nullptr || PChar->PTreasurePool != this)
    {
        ShowWarning("CTreasurePool::PassItem() - PChar was null, or PTreasurePool mismatched.");
        return;
    }

    if (SlotID >= TREASUREPOOL_SIZE)
    {
        return;
    }

    LotInfo li;
    li.lot               = 0;
    li.member            = PChar;
    bool hasLottedBefore = false;

    // if this member has lotted on this item previously, set their lot to 0.
    for (auto& Lotter : m_PoolItems[SlotID].Lotters)
    {
        if (Lotter.member->id == PChar->id)
        {
            Lotter.lot      = 0;
            hasLottedBefore = true;
            break;
        }
    }

    if (!hasLottedBefore)
    {
        m_PoolItems[SlotID].Lotters.emplace_back(li);
    }

    // Find the highest lotter
    CCharEntity* highestLotter = nullptr;
    uint16       highestLot    = 0;
    for (const LotInfo& lotInfo : m_PoolItems[SlotID].Lotters)
    {
        if (lotInfo.lot > highestLot)
        {
            highestLotter = lotInfo.member;
            highestLot    = lotInfo.lot;
        }
    }

    uint16 PassedLot = 65535; // passed mask is FF FF
    // XI: Forever Offline (2026-12-19): a noshare member (a squad mate's body) passes everything, so its passes are not told:
    // a line for every mate and every drop filled the log. A lot it takes back is told, for it changes who leads.
    if (!noshare::Has(PChar->id) || hasLottedBefore)
    {
        // Player lots Item for XXX message
        for (const auto& member : m_Members)
        {
            member->pushPacket<GP_SERV_COMMAND_TROPHY_SOLUTION>(highestLotter, highestLot, PChar, SlotID, PassedLot);
        }
    }

    // if all lotters have lotted, evaluate immediately.
    // XI: Forever Offline (2026-12-15, Discord Syfin): a noshare member counts as having passed (allDecided)
    if (allDecided(SlotID))
    {
        checkTreasureItem(m_Tick, SlotID);
    }
}

// XI: Forever Offline (2026-12-15, Discord Syfin): every member lotted or passed, a noshare member counting as passed
// whether or not it did (it never gets the drop, so the item does not wait for it)
auto CTreasurePool::allDecided(const uint8 SlotID) const -> bool
{
    const auto& lotters = m_PoolItems[SlotID].Lotters;
    size_t      decided = lotters.size();
    // (2026-12-18, Discord Jaymz) a Rare only a noshare member can take waits for its lot (noshareMayTake)
    const bool mayTake = noshareMayTake(SlotID);
    for (const auto* member : m_Members)
    {
        if (noshare::Has(member->id) && !mayTake &&
            std::ranges::none_of(lotters,
                                 [member](const LotInfo& info)
                                 {
                                     return info.member->id == member->id;
                                 }))
        {
            ++decided;
        }
    }

    return decided == memberCount();
}

// XI: Forever Offline (2026-12-18, Discord Jaymz "auto loot passes rares you have"): true when the item is Rare, the pool has
// a noshare member (a squad mate's body with "Gil and drops"), and every member that is not noshare already holds one. As on
// retail, where the others could still lot a Rare you hold: the body may lot and win it, instead of the item being lost.
auto CTreasurePool::noshareMayTake(const uint8 SlotID) const -> bool
{
    const uint16 itemId = m_PoolItems[SlotID].ID;
    const auto*  PItem  = itemId != 0 ? xi::items::lookup(itemId) : nullptr;
    if (PItem == nullptr || !PItem->hasFlag(xi::ItemFlag::Rare))
    {
        return false;
    }

    bool anyNoshare = false;
    for (auto* member : m_Members)
    {
        if (noshare::Has(member->id))
        {
            anyNoshare = true;
        }
        else if (!charutils::HasItem(member, itemId))
        {
            return false;
        }
    }

    return anyNoshare;
}

auto CTreasurePool::hasLottedItem(CCharEntity* PChar, uint8 SlotID) -> bool
{
    if (SlotID >= TREASUREPOOL_SIZE)
    {
        return false;
    }

    return std::ranges::any_of(m_PoolItems[SlotID].Lotters,
                               [&](const auto& lotter)
                               {
                                   return lotter.member->id == PChar->id;
                               });
}

auto CTreasurePool::hasPassedItem(CCharEntity* PChar, uint8 SlotID) -> bool
{
    if (SlotID >= TREASUREPOOL_SIZE)
    {
        return false;
    }

    const auto& lotters = m_PoolItems[SlotID].Lotters;

    const auto it = std::ranges::find_if(lotters,
                                         [&](const auto& lotter)
                                         {
                                             return lotter.member->id == PChar->id;
                                         });

    return it != lotters.end() && it->lot == 0;
}

void CTreasurePool::checkItems(timer::time_point tick)
{
    if (m_count != 0)
    {
        if ((tick - m_Tick > treasure_checktime))
        {
            for (uint8 i = 0; i < TREASUREPOOL_SIZE; ++i)
            {
                checkTreasureItem(tick, i);
            }
            m_Tick = tick;
        }
    }
}

void CTreasurePool::checkTreasureItem(timer::time_point tick, uint8 SlotID)
{
    if (m_PoolItems[SlotID].ID == 0)
    {
        return;
    }

    const auto& timeStamp = m_PoolItems[SlotID].TimeStamp;
    if (!timeStamp.has_value() || (tick - *timeStamp) > treasure_livetime ||
        (memberCount() == 1 && (m_Members[0]->getStorage(xi::Container::Inventory)->GetFreeSlotsCount() != 0 ||
                                dropstore::Wants(m_Members[0], m_PoolItems[SlotID].ID))) || // XI: Forever Offline (2026-12-18): dropstore
        allDecided(SlotID)) // XI: Forever Offline (2026-12-15, Discord Syfin): was Lotters.size() == memberCount()
    {
        // Find item's highest lotter
        LotInfo    highestInfo;
        const bool mayTake = noshareMayTake(SlotID); // (2026-12-18, Discord Jaymz) a Rare nobody else can hold

        for (auto curInfo : m_PoolItems[SlotID].Lotters)
        {
            // XI: Forever Offline (2026-12-15, Discord Syfin): a noshare member never wins (a lot from before it was set)
            if (noshare::Has(curInfo.member->id) && !mayTake)
            {
                continue;
            }

            if (curInfo.lot > highestInfo.lot)
            {
                highestInfo = curInfo;
            }
        }

        // Check to see if we have any lotters (excluding anyone who passed)
        if (highestInfo.member != nullptr && highestInfo.lot != 0)
        {
            // XI: Forever Offline (2026-12-18): to the winner's trove, when the winner asked for that (dropstore)
            if (dropstore::Take(highestInfo.member, m_PoolItems[SlotID].ID))
            {
                treasureWon(highestInfo.member, SlotID);
            }
            else if (highestInfo.member->getStorage(xi::Container::Inventory)->GetFreeSlotsCount() != 0)
            {
                // add item as they have room!
                auto transaction = ItemClaimTransaction::start(highestInfo.member);
                if (transaction && transaction->give(xi::Container::Inventory, m_PoolItems[SlotID].ID, 1, Silence::Yes) && transaction->commit())
                {
                    treasureWon(highestInfo.member, SlotID);
                }
                else
                {
                    treasureError(highestInfo.member, SlotID);
                }
            }
            else
            {
                // drop the item
                treasureLost(SlotID);
            }
        }
        else
        {
            // No one has lotted on this item - Give to random member who has not passed
            std::vector<CCharEntity*> candidates;
            for (auto& member : m_Members)
            {
                if (charutils::HasItem(member, m_PoolItems[SlotID].ID) && xi::items::lookup(m_PoolItems[SlotID].ID)->hasFlag(xi::ItemFlag::Rare))
                {
                    continue;
                }

                // XI: Forever Offline (2026-12-15, Discord Syfin): a noshare member (a squad mate's body) is never drawn
                if (noshare::Has(member->id) && !mayTake)
                {
                    continue;
                }

                if (!hasPassedItem(member, SlotID) &&
                    (member->getStorage(xi::Container::Inventory)->GetFreeSlotsCount() != 0 || dropstore::Wants(member, m_PoolItems[SlotID].ID)))
                {
                    candidates.emplace_back(member);
                }
            }

            if (candidates.empty())
            {
                treasureLost(SlotID);
            }
            else
            {
                // select random member from this pool to give item to
                CCharEntity* PChar = candidates.at(xirand::GetRandomNumber(candidates.size()));

                // XI: Forever Offline (2026-12-18): to that member's trove, when the member asked for that (dropstore)
                if (dropstore::Take(PChar, m_PoolItems[SlotID].ID))
                {
                    treasureWon(PChar, SlotID);
                    return;
                }

                auto transaction = ItemClaimTransaction::start(PChar);
                if (transaction && transaction->give(xi::Container::Inventory, m_PoolItems[SlotID].ID, 1, Silence::Yes) && transaction->commit())
                {
                    treasureWon(PChar, SlotID);
                }
                else
                {
                    treasureError(PChar, SlotID);
                }
            }
        }
    }
}

void CTreasurePool::treasureWon(CCharEntity* winner, uint8 SlotID)
{
    if (winner == nullptr || winner->PTreasurePool != this || m_PoolItems[SlotID].ID == 0)
    {
        ShowWarning("CTreasurePool::TreasureError() - Winner, or Winner Treasure Pool mismatch, or Pool ID = 0.");
        return;
    }

    m_PoolItems[SlotID].TimeStamp = std::nullopt;

    for (const auto& member : m_Members)
    {
        member->pushPacket<GP_SERV_COMMAND_TROPHY_SOLUTION>(winner, SlotID, 0, GP_TROPHY_SOLUTION_STATE::Win);
    }
    m_count--;

    m_PoolItems[SlotID].ID = 0;
    m_PoolItems[SlotID].Lotters.clear();
}

void CTreasurePool::treasureError(CCharEntity* winner, uint8 SlotID)
{
    if (winner == nullptr || winner->PTreasurePool != this || m_PoolItems[SlotID].ID == 0)
    {
        ShowWarning("CTreasurePool::TreasureError() - Winner, or Winner Treasure Pool mismatch, or Pool ID = 0.");
        return;
    }

    m_PoolItems[SlotID].TimeStamp = std::nullopt;

    for (const auto& member : m_Members)
    {
        member->pushPacket<GP_SERV_COMMAND_TROPHY_SOLUTION>(winner, SlotID, -1, GP_TROPHY_SOLUTION_STATE::WinError);
    }
    m_count--;

    m_PoolItems[SlotID].ID = 0;
    m_PoolItems[SlotID].Lotters.clear();
}

// XI: Forever Offline (2026-12-15, Discord Syfin): the characters that never get a drop (treasure_pool.h, noshare)
namespace noshare
{

namespace
{
std::unordered_set<uint32> ids;
} // namespace

void Set(const uint32 charId, const bool on)
{
    if (on)
    {
        ids.insert(charId);
    }
    else
    {
        ids.erase(charId);
    }
}

auto Has(const uint32 charId) -> bool
{
    return !ids.empty() && ids.contains(charId);
}

} // namespace noshare

// XI: Forever Offline (2026-12-18): drops that go to the trove (treasure_pool.h, dropstore)
namespace dropstore
{

namespace
{
Fn wantsFn = nullptr;
Fn takeFn  = nullptr;
} // namespace

void Set(const Fn wants, const Fn take)
{
    wantsFn = wants;
    takeFn  = take;
}

auto Wants(CCharEntity* PChar, const uint16 itemId) -> bool
{
    return wantsFn != nullptr && PChar != nullptr && wantsFn(PChar, itemId);
}

auto Take(CCharEntity* PChar, const uint16 itemId) -> bool
{
    return takeFn != nullptr && PChar != nullptr && takeFn(PChar, itemId);
}

} // namespace dropstore

void CTreasurePool::treasureLost(uint8 SlotID)
{
    if (m_PoolItems[SlotID].ID == 0)
    {
        ShowWarning("Pool Items for SlotID (%d) was 0.", SlotID);
        return;
    }

    m_PoolItems[SlotID].TimeStamp = std::nullopt;

    for (const auto& member : m_Members)
    {
        member->pushPacket<GP_SERV_COMMAND_TROPHY_SOLUTION>(SlotID, GP_TROPHY_SOLUTION_STATE::WinError);
    }
    m_count--;

    m_PoolItems[SlotID].ID = 0;
    m_PoolItems[SlotID].Lotters.clear();
}
