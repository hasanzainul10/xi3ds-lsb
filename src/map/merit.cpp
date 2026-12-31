/*
===========================================================================

  Copyright (c) 2010-2015 Darkstar Dev Teams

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

#include "merit.h"
#include "entities/char_entity.h"

#include "data/datasets/merits/dataset.h"
#include "data/datasets/weapon_skills/dataset.h"
#include "packets/s2c/0x0aa_magic_data.h"
#include "packets/s2c/0x0ac_command_data.h"
#include "utils/charutils.h"
#include "utils/hardcoreutils.h"
#include "utils/dataset_loader.h"
#include "zone.h"

#include <algorithm>
#include <exception>
#include <span>
#include <string>
#include <unordered_map>
#include <utility>

#define MAX_LIMIT_POINTS 10000

namespace
{

using MeritsDataset = xi::data::datasets::merits::Dataset;

xi::data::Merits                                        meritData{};
std::unordered_map<uint16, xi::data::MeritCategoryData> categoryById;
std::unordered_map<uint16, uint16>                      meritIndexById;
Merit_t                                                 meritDefaults[kMeritPacketSlots]{};

// (XI: Forever Offline, 2026-12-06, Penta, JDHenry86, Hexblood, krazy; the user chose "expanded caps, earned", a world
// setting, hardcore always era) map.MERIT_CAPS_EXPANDED: the era module (modules/era/data/merits.yaml) cuts every merit
// and group down to the 75 era's caps (HP 8, an attribute 5, group 2 three each and six a job...). With the switch on,
// a regular or Randomized character gets the later caps of the game's own data/merits.yaml (HP 15, attributes 15, group
// 2 five each and ten a job, ...) for every merit the era keeps, still earned with merit points. What an upgrade does
// stays the era's (values, the spells group 2 teaches), merits the era switches off stay off, and the level caps on how
// many upgrades count are unchanged (10 at 75). Iron, Steel, Silver and Era keep the era caps.
xi::data::Merits                   expandedData{};
std::unordered_map<uint16, size_t> expandedIndexById;   // merit id -> its entry in expandedData
std::unordered_map<uint16, uint16> expandedCategoryMax; // category id -> its later total
bool                               expandedLoaded = false;

auto expandedFor(const CCharEntity* PChar) -> bool
{
    return expandedLoaded && PChar != nullptr && settings::get<uint8>("map.MERIT_CAPS_EXPANDED") != 0 &&
           !hardcoreutils::isHardcore(hardcoreutils::mode(PChar)) && !hardcoreutils::isEra(hardcoreutils::mode(PChar));
}

// a merit grants only what it names, so sharing a name with a spell grants nothing
auto resolveGrant(const std::unordered_map<std::string, uint16>& lookup,
                  const std::string&                             declared,
                  const std::string&                             merit,
                  const std::string_view                         table) -> uint16
{
    if (declared.empty())
    {
        return 0;
    }

    const auto match = lookup.find(declared);
    if (match == lookup.end())
    {
        ShowErrorFmt("merit {} names '{}', which is not in {}", merit, declared, table);
        return 0;
    }

    return match->second;
}

auto nextUpgradeCost(const Merit_t& merit) -> uint8
{
    if (merit.costs == nullptr || merit.upgrade == 0)
    {
        return 0;
    }

    return merit.costs[std::min<uint8>(merit.count, merit.upgrade - 1)];
}

// the id with its in-category offset masked off
constexpr auto categoryOf(const xi::Merit merit) -> uint16
{
    return static_cast<uint16>(merit) & 0xFFC0;
}

} // namespace

CMeritPoints::CMeritPoints(CCharEntity* PChar)
: m_PChar(PChar)
{
    std::memcpy(merits, meritDefaults, sizeof(merits));

    if (expandedFor(PChar))
    {
        for (auto& merit : merits)
        {
            if (merit.upgrade == 0)
            {
                continue; // switched off in the era: stays off
            }

            const auto found = expandedIndexById.find(merit.id);
            if (found == expandedIndexById.end())
            {
                continue;
            }

            const auto& entry = expandedData.Entries[found->second];
            if (entry.MaxUpgrades > merit.upgrade && entry.UpgradeCosts.size() >= entry.MaxUpgrades)
            {
                merit.upgrade = entry.MaxUpgrades;
                merit.costs   = entry.UpgradeCosts.data();
            }
        }
    }

    LoadMeritPoints(PChar->id);

    // (XI: Forever Offline, 2026-11-25, krazy; the user chose "every merit starts at its maximum") map.FULL_MERITS: the
    // server already lets every merit past its group limit (RaiseMerit), but the game's own merit menu still greys a
    // merit out once its group looks full by the menu's count (HP 8/8 left MP grey), so the request never came. With the
    // switch on, every merit is simply at its maximum, nothing to spend. Done in memory at each log in and not saved, so
    // switching Full merits off gives the character back exactly what it had bought. Merits that teach a spell or a
    // weapon skill teach it too (for this session; the spell list was loaded before this, in LoadChar).
    if (PChar != nullptr && settings::get<uint8>("map.FULL_MERITS") != 0)
    {
        for (auto& merit : merits)
        {
            if (merit.upgrade == 0 || merit.count >= merit.upgrade)
            {
                continue;
            }

            merit.count = merit.upgrade;
            merit.next  = nextUpgradeCost(merit);

            if (merit.spellid != 0)
            {
                charutils::addSpell(PChar, merit.spellid);
            }

            if (merit.wsunlockid != 0 && !charutils::hasLearnedWeaponskill(PChar, merit.wsunlockid))
            {
                charutils::addLearnedWeaponskill(PChar, merit.wsunlockid);
            }
        }
    }
}

void CMeritPoints::LoadMeritPoints(const uint32 charid)
{
    m_held.clear();
    for (auto& merit : merits)
    {
        merit.count = 0;
        merit.next  = nextUpgradeCost(merit);
    }

    const auto rset = db::preparedStmt("SELECT meritid, upgrades FROM char_merit WHERE charid = ?", charid);
    FOR_DB_MULTIPLE_RESULTS(rset)
    {
        const auto meritID  = rset->get<uint32>("meritid");
        const auto upgrades = rset->get<uint32>("upgrades");
        const auto index    = meritIndexById.find(static_cast<uint16>(meritID));
        if (index == meritIndexById.end())
        {
            continue;
        }

        auto& merit = merits[index->second];
        merit.count = static_cast<uint8>(std::min<uint32>(upgrades, merit.upgrade));
        if (upgrades > merit.upgrade)
        {
            m_held[merit.id] = static_cast<uint8>(std::min<uint32>(upgrades, 255));
        }
        merit.next  = nextUpgradeCost(merit);
    }
}

void CMeritPoints::SaveMeritPoints(const uint32 charid)
{
    for (const auto& merit : merits)
    {
        // (XI: Forever Offline, 2026-12-06) upgrades held above this world's maximum stay in the database while the
        // merit is still at that maximum (lowering it on purpose lets them go; a merit the era switches off keeps them)
        uint8      stored = merit.count;
        const auto held   = m_held.find(merit.id);
        if (held != m_held.end() && merit.count >= merit.upgrade)
        {
            stored = std::max(stored, held->second);
        }

        if (stored > 0)
        {
            db::preparedStmt("INSERT INTO char_merit (charid, meritid, upgrades) "
                             "VALUES(?, ?, ?) "
                             "ON DUPLICATE KEY UPDATE upgrades = ?",
                             charid,
                             merit.id,
                             stored,
                             stored);
        }
        else
        {
            db::preparedStmt("DELETE FROM char_merit "
                             "WHERE charid = ? "
                             "AND meritid = ?",
                             charid,
                             merit.id);
        }
    }
}

auto CMeritPoints::GetLimitPoints() const -> uint16
{
    return m_LimitPoints;
}

auto CMeritPoints::GetMeritPoints() const -> uint8
{
    return m_MeritPoints;
}

auto CMeritPoints::GetMeritCountInSameCategory(const xi::Merit merit) const -> uint16
{
    if (!this->IsMeritExist(merit))
    {
        return 0;
    }

    const auto category = categoryById.find(categoryOf(merit));
    if (category == categoryById.end())
    {
        return 0;
    }

    uint16 total = 0;
    for (uint8 i = 0; i < category->second.Count; ++i)
    {
        total += merits[category->second.Offset + i].count;
    }

    return total;
}

// true - If merit was added

auto CMeritPoints::AddLimitPoints(const uint16 points) -> bool
{
    m_LimitPoints += points;

    if (m_LimitPoints >= MAX_LIMIT_POINTS)
    {
        // check if player has reached cap
        if (m_MeritPoints == settings::get<uint8>("map.MAX_MERIT_POINTS") + GetMeritValueFor(xi::Merit::MaxMerit, m_PChar))
        {
            m_LimitPoints = MAX_LIMIT_POINTS - 1;
            return false;
        }

        uint8 MeritPoints = std::min(m_MeritPoints + m_LimitPoints / MAX_LIMIT_POINTS, settings::get<uint8>("map.MAX_MERIT_POINTS") + GetMeritValueFor(xi::Merit::MaxMerit, m_PChar));

        m_LimitPoints = m_LimitPoints % MAX_LIMIT_POINTS;

        if (m_MeritPoints != MeritPoints)
        {
            m_MeritPoints = MeritPoints;
            return true;
        }
    }
    return false;
}

void CMeritPoints::SetLimitPoints(const uint16 points)
{
    m_LimitPoints = std::min<uint16>(points, MAX_LIMIT_POINTS - 1);
}

void CMeritPoints::SetMeritPoints(const uint16 points)
{
    // (Squadmates V2 step 5b: its OWN Max Merit upgrades decide how many points it may hold, never its owner's)
    m_MeritPoints = std::min<uint8>(static_cast<uint8>(points), settings::get<uint8>("map.MAX_MERIT_POINTS") + GetMeritValueFor(xi::Merit::MaxMerit, m_PChar));
}

/************************************************************************
 *                                                                       *
 *  Check the availability of merit. Should only be used if receiving    *
 *  meritid from a character                                             *
 *                                                                       *
 ************************************************************************/

auto CMeritPoints::IsMeritExist(const xi::Merit merit) const -> bool
{
    if (!meritIndexById.contains(static_cast<uint16>(merit)))
    {
        return false;
    }

    return true;
}

auto CMeritPoints::GetMerit(const xi::Merit merit) -> const Merit_t*
{
    return GetMeritPointer(merit);
}

auto CMeritPoints::GetMeritByIndex(const uint16 index) const -> const Merit_t*
{
    if (index >= kMeritPacketSlots)
    {
        ShowWarning("Invalid Merit Index (%d) passed to function.", index);
        return nullptr;
    }

    return &merits[index];
}

auto CMeritPoints::GetMeritPointer(const xi::Merit merit) -> Merit_t*
{
    const auto index = meritIndexById.find(static_cast<uint16>(merit));
    if (index == meritIndexById.end())
    {
        return nullptr;
    }

    return &merits[index->second];
}

void CMeritPoints::RaiseMerit(const xi::Merit merit)
{
    Merit_t* PMerit = GetMeritPointer(merit);
    if (!PMerit)
    {
        return;
    }

    const auto category = categoryById.find(categoryOf(merit));
    if (category == categoryById.end())
    {
        return;
    }

    // (XI: Forever Offline, 2026-11-22, PTgamerguy, Ricc) map.FULL_MERITS: no per-group cap, every merit to its own maximum
    // (2026-12-06) map.MERIT_CAPS_EXPANDED: the group's later total for a regular or Randomized character
    uint16 groupMax = category->second.MaxUpgrades;
    if (groupMax > 0 && expandedFor(m_PChar))
    {
        const auto later = expandedCategoryMax.find(categoryOf(merit));
        if (later != expandedCategoryMax.end())
        {
            groupMax = std::max(groupMax, later->second);
        }
    }

    const bool groupRoom = settings::get<uint8>("map.FULL_MERITS") != 0 || GetMeritCountInSameCategory(merit) < groupMax;
    if (m_MeritPoints >= PMerit->next && PMerit->count < PMerit->upgrade && groupRoom)
    {
        m_MeritPoints -= PMerit->next;

        if (PMerit->spellid != 0)
        {
            if (charutils::addSpell(m_PChar, PMerit->spellid))
            {
                charutils::SaveSpell(m_PChar, PMerit->spellid);
                m_PChar->pushPacket<GP_SERV_COMMAND_MAGIC_DATA>(m_PChar);
            }
        }

        if (PMerit->wsunlockid != 0 && !charutils::hasLearnedWeaponskill(m_PChar, PMerit->wsunlockid))
        {
            charutils::addLearnedWeaponskill(m_PChar, PMerit->wsunlockid);
            charutils::BuildingCharWeaponSkills(m_PChar);
            charutils::SaveLearnedAbilities(m_PChar);
            m_PChar->pushPacket<GP_SERV_COMMAND_COMMAND_DATA>(m_PChar);
        }

        PMerit->count++;
        PMerit->next = nextUpgradeCost(*PMerit);

        // Reset traits
        charutils::BuildingCharTraitsTable(m_PChar);
    }
}

void CMeritPoints::LowerMerit(const xi::Merit merit)
{
    Merit_t* PMerit = GetMeritPointer(merit);
    if (!PMerit)
    {
        return;
    }

    if (PMerit->count > 0)
    {
        --PMerit->count;
        PMerit->next = nextUpgradeCost(*PMerit);
    }

    if (PMerit->spellid != 0 && PMerit->count == 0)
    {
        if (charutils::delSpell(m_PChar, PMerit->spellid))
        {
            charutils::DeleteSpell(m_PChar, PMerit->spellid);
            m_PChar->pushPacket<GP_SERV_COMMAND_MAGIC_DATA>(m_PChar);

            // Reset traits
            charutils::BuildingCharTraitsTable(m_PChar);
        }
    }

    if (PMerit->wsunlockid != 0 && PMerit->count == 0 && charutils::hasLearnedWeaponskill(m_PChar, PMerit->wsunlockid))
    {
        charutils::delLearnedWeaponskill(m_PChar, PMerit->wsunlockid);
        charutils::BuildingCharWeaponSkills(m_PChar);
        charutils::SaveLearnedAbilities(m_PChar);
        m_PChar->pushPacket<GP_SERV_COMMAND_COMMAND_DATA>(m_PChar);
    }
}

namespace meritoverlay
{

namespace
{
std::unordered_map<uint32, uint32> owners; // body character id -> owner character id
}

void Set(const uint32 bodyId, const uint32 ownerId)
{
    if (ownerId == 0 || ownerId == bodyId)
    {
        owners.erase(bodyId);
    }
    else
    {
        owners[bodyId] = ownerId;
    }
}

auto OwnerOf(const uint32 bodyId) -> uint32
{
    const auto it = owners.find(bodyId);
    return it != owners.end() ? it->second : 0;
}

} // namespace meritoverlay

// (XI: Forever Offline, 2026-12-11, Squadmates V2 step 5b) see merit.h. One look in a small map, and only for a body with
// the perk on one look for its owner in its own area (never a search through every zone).
auto CMeritPoints::Counting() -> CMeritPoints*
{
    if (m_PChar == nullptr || m_PChar->loc.zone == nullptr)
    {
        return this;
    }

    const uint32 ownerId = meritoverlay::OwnerOf(m_PChar->id);
    if (ownerId == 0)
    {
        return this;
    }

    CCharEntity* POwner = m_PChar->loc.zone->GetCharByID(ownerId);
    CMeritPoints* POwnerMerits = POwner != nullptr ? POwner->PMeritPoints.get() : nullptr;
    if (POwner == m_PChar || POwnerMerits == nullptr || POwnerMerits == this)
    {
        return this;
    }

    return POwnerMerits;
}

auto CMeritPoints::GetMeritCountCounting(const xi::Merit merit) -> uint8
{
    const Merit_t* PMerit = Counting()->GetMeritPointer(merit);
    return PMerit != nullptr ? PMerit->count : 0;
}

auto CMeritPoints::GetMeritValue(const xi::Merit merit, const CCharEntity* PChar) -> int32
{
    // (Squadmates V2 step 5b) the owner's upgrades, for this character's own main job and level
    return Counting()->GetMeritValueFor(merit, PChar);
}

auto CMeritPoints::GetMeritValueFor(const xi::Merit merit, const CBattleEntity* PChar) -> int32
{
    const Merit_t* PMerit     = GetMeritPointer(merit);
    uint16         meritValue = 0;

    if (PMerit && PChar != nullptr)
    {
        // general categories apply to every job, the rest need the merit's job at 75+
        if (PMerit->category <= xi::MeritCategory::Others ||
            (PMerit->jobs & (1 << (static_cast<uint8>(PChar->GetMJob()) - 1)) && PChar->GetMLevel() >= 75))
        {
            if (merit == xi::Merit::MaxMerit)
            {
                meritValue = PMerit->count;
            }
            else
            {
                meritValue = std::min(PMerit->count, meritData.LevelCaps[PChar->GetMLevel()]);
            }
        }

        if (PMerit->category == xi::MeritCategory::WeaponSkills && PChar->GetMLevel() < 96)
        {
            meritValue = 0;
        }

        meritValue *= PMerit->value;
    }

    return meritValue;
}

namespace meritNameSpace
{

auto GetSkillMerit(const xi::SkillType skill) -> std::optional<xi::Merit>
{
    const auto match = meritData.MeritBySkill.find(skill);
    if (match == meritData.MeritBySkill.end())
    {
        return std::nullopt;
    }

    return match->second;
}

void LoadMeritsList()
{
    meritData = xi::data::loadDataset<MeritsDataset>();
    meritIndexById.clear();

    if (meritData.Entries.size() > kMeritPacketSlots)
    {
        ShowErrorFmt("data/merits.yaml holds {} merits, but only {} fit the client's slots", meritData.Entries.size(), kMeritPacketSlots);
        return;
    }

    std::unordered_map<std::string, uint16> wsUnlocks;
    for (const auto& weaponSkill : xi::data::loadDataset<xi::data::datasets::weapon_skills::Dataset>())
    {
        if (weaponSkill.Unlock != xi::WsUnlock::None)
        {
            wsUnlocks.emplace(weaponSkill.Name, std::to_underlying(weaponSkill.Unlock));
        }
    }

    categoryById.clear();
    for (const auto& category : meritData.Categories)
    {
        categoryById[std::to_underlying(category.Id)] = category;
    }

    // (2026-12-06) map.MERIT_CAPS_EXPANDED: the game's own data/merits.yaml without the era module over it, for its caps.
    // (2026-12-07, krazy, Art-Machine, Phenomffxi: the switch did nothing) loaded always, because the launcher changes the
    // settings while the servers run (the settings file watcher reloads them) and this list is only made at start; the
    // switch itself is read whenever a character logs in or raises a merit
    expandedLoaded = false;
    expandedIndexById.clear();
    expandedCategoryMax.clear();
    {
        try
        {
            expandedData = MeritsDataset::decode(xi::data::loadMergedYaml("data/merits.yaml", std::span<const std::string>{}));
            for (size_t index = 0; index < expandedData.Entries.size(); ++index)
            {
                expandedIndexById[std::to_underlying(expandedData.Entries[index].Id)] = index;
            }

            for (const auto& category : expandedData.Categories)
            {
                expandedCategoryMax[std::to_underlying(category.Id)] = category.MaxUpgrades;
            }

            expandedLoaded = true;
            ShowInfoFmt("[merits] Expanded merit caps ready ({}: map.MERIT_CAPS_EXPANDED)", settings::get<uint8>("map.MERIT_CAPS_EXPANDED") != 0 ? "on" : "off");
        }
        catch (const std::exception& error)
        {
            ShowErrorFmt("[merits] Expanded merit caps: data/merits.yaml could not be read ({}); the era's caps stay", error.what());
        }
    }

    for (size_t index = 0; index < meritData.Entries.size(); ++index)
    {
        const auto& entry = meritData.Entries[index];
        const auto  name  = std::string{ xi::data::EnumTraits<xi::Merit>::toName(entry.Id) };

        uint32 jobs{};
        for (const auto job : entry.Jobs)
        {
            jobs |= 1u << (std::to_underlying(job) - 1);
        }

        Merit_t merit{
            .value      = entry.Value,
            .upgrade    = entry.MaxUpgrades,
            .jobs       = jobs,
            .category   = entry.Category,
            .spellid    = std::to_underlying(entry.Spell),
            .wsunlockid = resolveGrant(wsUnlocks, entry.WeaponSkill, name, "weapon_skills"),
            .costs      = entry.UpgradeCosts.data(),
        };

        merit.id   = std::to_underlying(entry.Id);
        merit.next = nextUpgradeCost(merit);

        meritDefaults[index]     = merit;
        meritIndexById[merit.id] = static_cast<uint16>(index);
    }
}

}; // namespace meritNameSpace
