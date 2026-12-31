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

#include <algorithm>
#include <array>

#include "entities/pet_entity.h"

#include "data/enums/mob_mod.h"
#include "mob_spell_container.h"
#include "recast_container.h"
#include "status_effect_container.h"
#include "utils/battleutils.h"

CMobSpellContainer::CMobSpellContainer(CMobEntity* PMob)
: m_PMob(PMob)
, m_POwner(PMob)
{
}

// XI: Forever Offline (unified gambits): the spell list of a character run by the gambit engine (gambit_char_controller.cpp).
// Everything the engine reads (MP, recasts, status, targets) is the owner's; a character has no mob mods, so the random
// picks that weigh them (GetSpell, GetAggroSpell) see 0.
CMobSpellContainer::CMobSpellContainer(CBattleEntity* POwner)
: m_PMob(dynamic_cast<CMobEntity*>(POwner))
, m_POwner(POwner)
{
}

auto CMobSpellContainer::MobMod(const xi::MobMod mod) const -> int32
{
    if (m_PMob == nullptr)
    {
        return 0;
    }

    return m_PMob->getMobMod(mod);
}

void CMobSpellContainer::ClearSpells()
{
    m_gaList.clear();
    m_damageList.clear();
    m_buffList.clear();
    m_debuffList.clear();
    m_healList.clear();
    m_naList.clear();
    m_raiseList.clear();
    m_severeList.clear();
    m_hasSpells = false;
}

void CMobSpellContainer::AddSpell(xi::Spell spellId)
{
    // get spell
    CSpell* spell = spell::GetSpell(spellId);

    if (spell == nullptr)
    {
        ShowDebug("Missing spellID = %d, given to mob. Check data/spells.yaml", static_cast<uint16>(spellId));
        return;
    }

    m_hasSpells = true;

    // add spell to correct vector
    // try to add it to ga list first
    if (spell->getAOE() != xi::SpellAoe::None && spell->canTargetEnemy())
    {
        m_gaList.emplace_back(spellId);
    }
    else if (spell->isSevere())
    {
        // select spells like death and impact
        m_severeList.emplace_back(spellId);
    }
    else if (spell->canTargetEnemy() && !spell->isSevere())
    {
        // add to damage list
        m_damageList.emplace_back(spellId);
    }
    else if (spell->isDebuff())
    {
        m_debuffList.emplace_back(spellId);
    }
    else if (spell->isNa())
    {
        // na spell and erase
        m_naList.emplace_back(spellId);
    }
    else if (spell->isRaise())
    {
        // raise family
        m_raiseList.emplace_back(spellId);
    }
    else if (spell->isHeal())
    { // includes blue mage healing spells, wild carrot etc
        // add to healing
        m_healList.emplace_back(spellId);
    }
    else if (spell->isBuff())
    {
        // buff
        m_buffList.emplace_back(spellId);
    }
    else
    {
        ShowDebug("Where does this spell go? %d", static_cast<uint16>(spellId));
    }
}

void CMobSpellContainer::RemoveSpell(xi::Spell spellId)
{
    auto findAndRemove = [](std::vector<xi::Spell>& list, xi::Spell id)
    {
        std::erase(list, id);
    };

    findAndRemove(m_gaList, spellId);
    findAndRemove(m_damageList, spellId);
    findAndRemove(m_buffList, spellId);
    findAndRemove(m_debuffList, spellId);
    findAndRemove(m_healList, spellId);
    findAndRemove(m_naList, spellId);
    findAndRemove(m_raiseList, spellId);

    m_hasSpells = !(m_gaList.empty() && m_damageList.empty() && m_buffList.empty() && m_debuffList.empty() && m_healList.empty() && m_naList.empty() && m_raiseList.empty());
}

// Used in Gambits to see if the Trust can cast the spell
// Used in mob/automaton AI to see if the spell is castable
auto CMobSpellContainer::GetAvailable(xi::Spell spellId) -> Maybe<xi::Spell>
{
    auto* spell    = spell::GetSpell(spellId);
    bool  enoughMP = spell->getMPCost() <= m_POwner->health.mp ||
                     spell->getSkillType() == xi::SkillType::Ninjutsu ||
                     spell->getSkillType() == xi::SkillType::Singing ||
                     spell->getSkillType() == xi::SkillType::WindInstrument ||
                     spell->getSkillType() == xi::SkillType::StringInstrument ||
                     spell->getSkillType() == xi::SkillType::Geomancy ||
                     m_POwner->StatusEffectContainer->HasStatusEffect(xi::StatusEffect::Manafont);

    bool isNotInRecast = !m_POwner->PRecastContainer->Has(xi::RecastType::Magic, static_cast<xi::Recast>(spellId));

    if (!isNotInRecast || !enoughMP)
    {
        return std::nullopt;
    }

    return spellId;
}

// The Prime avatars have a low resistance rank even for the element they always absorb.
auto CMobSpellContainer::ElementalAbsorption(const CBattleEntity* target, xi::Element element) -> int16
{
    if (element < xi::Element::Fire || element > xi::Element::Dark)
    {
        return 0;
    }

    static constexpr std::array<xi::Mod, 8> absorbs{
        xi::Mod::FIRE_ABSORB, xi::Mod::ICE_ABSORB, xi::Mod::WIND_ABSORB, xi::Mod::EARTH_ABSORB,
        xi::Mod::LTNG_ABSORB, xi::Mod::WATER_ABSORB, xi::Mod::LIGHT_ABSORB, xi::Mod::DARK_ABSORB,
    };
    return target->getMod(absorbs[static_cast<std::size_t>(element) - 1]);
}

// Only automatic damage choices pass a target. Explicit spell and family requests keep their usual behavior.
auto CMobSpellContainer::GetBestAvailable(xi::SpellFamily family, const CBattleEntity* damageTarget) -> Maybe<xi::Spell>
{
    // XI: Forever Offline (2026-12-27, the owner on DEV: Protect IV on one member, Protect III on the next) a lasting buff
    // waits for its highest tier. The best one the caster has the MP for is remembered whether or not it is on recast;
    // when that one is on recast nothing is answered, so the rule waits the few seconds instead of going down a tier
    // that the member then keeps for half an hour. Cures and nukes still take the best one that is ready.
    const bool             waitsForBest = family == xi::SpellFamily::Protect || family == xi::SpellFamily::Shell ||
                                          family == xi::SpellFamily::Protectra || family == xi::SpellFamily::Shellra;
    Maybe<xi::Spell>       bestWithMP   = std::nullopt;
    std::vector<xi::Spell> matches;
    auto                   searchInList = [&](std::vector<xi::Spell>& list)
    {
        for (auto id : list)
        {
            auto* spell         = spell::GetSpell(id);
            bool  sameFamily    = (family == xi::SpellFamily::None) ? true : spell->getSpellFamily() == family;
            bool  enoughMP      = spell->getMPCost() <= m_POwner->health.mp ||
                                  spell->getSkillType() == xi::SkillType::Ninjutsu ||
                                  spell->getSkillType() == xi::SkillType::Singing ||
                                  spell->getSkillType() == xi::SkillType::WindInstrument ||
                                  spell->getSkillType() == xi::SkillType::StringInstrument ||
                                  spell->getSkillType() == xi::SkillType::Geomancy ||
                                  m_POwner->StatusEffectContainer->HasStatusEffect(xi::StatusEffect::Manafont); // (as GetAvailable)
            bool  isNotInRecast = !m_POwner->PRecastContainer->Has(xi::RecastType::Magic, static_cast<xi::Recast>(id));
            if (waitsForBest && sameFamily && enoughMP)
            {
                bestWithMP = id;
            }

            if (sameFamily && enoughMP && isNotInRecast && (damageTarget == nullptr || ElementalAbsorption(damageTarget, spell->getElement()) < 100))
            {
                matches.emplace_back(id);
            }
        };
    };

    // TODO: After a good refactoring, this sort of hack won't be needed...
    if (family == xi::SpellFamily::None)
    {
        searchInList(m_damageList);
    }
    else
    {
        searchInList(m_gaList);
        searchInList(m_damageList);
        searchInList(m_buffList);
        searchInList(m_debuffList);
        searchInList(m_healList);
        searchInList(m_naList);
        searchInList(m_raiseList);
    }

    // Assume the highest ID is the best (back of the vector)
    // TODO: These will need to be organised by family, then merged
    if (matches.empty())
    {
        return std::nullopt;
    }

    if (waitsForBest && bestWithMP.has_value() && bestWithMP.value() != matches.back())
    {
        return std::nullopt; // (the highest tier is on recast: wait for it)
    }

    return matches.back();
}

auto CMobSpellContainer::GetBestIndiSpell(CBattleEntity* PTarget) -> Maybe<xi::Spell>
{
    auto mJob          = PTarget->GetMJob();
    auto mTarget       = PTarget->GetBattleTarget();
    auto hitrate       = battleutils::GetHitRate(PTarget, mTarget);
    bool accBuffNeeded = hitrate < 65 ? true : false;
    auto mInt          = PTarget->getMod(xi::Mod::INT);
    auto tInt          = mTarget->getMod(xi::Mod::INT);
    auto intDiff       = mInt - tInt + 10;
    auto macc          = PTarget->getMod(xi::Mod::MACC);
    auto tMaeva        = mTarget->getMod(xi::Mod::MEVA);
    auto mSkill        = PTarget->GetSkill(xi::SkillType::ElementalMagic);
    auto maccFromInt   = mInt;

    if (mInt > tInt + 10)
    {
        maccFromInt = tInt + ((mInt - intDiff) * 0.5);
    }

    auto totalMacc      = mSkill + maccFromInt + macc;
    auto magicHitRate   = float(totalMacc - tMaeva) / 10;
    bool mAccBuffNeeded = magicHitRate < 10 ? true : false;

    Maybe<xi::Spell> choice    = std::nullopt;
    Maybe<xi::Spell> subChoice = xi::Spell::IndiRegen;

    switch (mJob)
    {
        case xi::Job::WAR:
        case xi::Job::MNK:
        case xi::Job::THF:
        case xi::Job::DRK:
        case xi::Job::BST:
        case xi::Job::RNG:
        case xi::Job::SAM:
        case xi::Job::DRG:
        case xi::Job::BLU:
        case xi::Job::COR:
        case xi::Job::PUP:
        case xi::Job::DNC:
        {
            if (accBuffNeeded)
            {
                choice = xi::Spell::IndiPrecision;
            }
            else
            {
                choice = xi::Spell::IndiFury;
            }
            subChoice = xi::Spell::IndiRegen;
            break;
        }
        case xi::Job::WHM:
        case xi::Job::BRD:
        case xi::Job::SMN:
        case xi::Job::GEO:
        {
            choice    = xi::Spell::IndiRefresh;
            subChoice = xi::Spell::IndiRefresh;
            break;
        }
        case xi::Job::BLM:
        case xi::Job::RDM:
        case xi::Job::SCH:
        {
            if (mAccBuffNeeded)
            {
                choice = xi::Spell::IndiFocus;
            }
            else
            {
                choice = xi::Spell::IndiAcumen;
            }
            subChoice = xi::Spell::IndiRefresh;
            break;
        }
        case xi::Job::PLD:
        case xi::Job::RUN:
        case xi::Job::NIN:
        {
            choice    = xi::Spell::IndiHaste;
            subChoice = xi::Spell::IndiRegen;
            break;
        }
        default:
            break;
    }

    if (PTarget->GetMLevel() < 20)
    {
        choice = std::nullopt;
    }
    else if (PTarget->GetMLevel() < 93)
    {
        choice = subChoice;
        if (subChoice == xi::Spell::IndiRefresh && PTarget->GetMLevel() < 30)
        {
            choice = xi::Spell::IndiRegen;
        }
    }

    return choice;
}

auto CMobSpellContainer::GetBestEntrustedSpell(CBattleEntity* PTarget) -> Maybe<xi::Spell>
{
    auto             mastersJob = PTarget->GetMJob();
    Maybe<xi::Spell> choice     = std::nullopt;

    switch (mastersJob)
    {
        case xi::Job::WAR:
        case xi::Job::MNK:
        case xi::Job::THF:
        case xi::Job::DRK:
        case xi::Job::BST:
        case xi::Job::RNG:
        case xi::Job::SAM:
        case xi::Job::DRG:
        case xi::Job::BLU:
        case xi::Job::COR:
        case xi::Job::PUP:
        case xi::Job::DNC:
            choice = xi::Spell::IndiFrailty;
            break;
        case xi::Job::WHM:
        case xi::Job::BRD:
        case xi::Job::SMN:
            choice = xi::Spell::IndiAcumen;
            break;
        case xi::Job::BLM:
        case xi::Job::RDM:
        case xi::Job::SCH:
        case xi::Job::PLD:
        case xi::Job::RUN:
            choice = xi::Spell::IndiRefresh;
            break;
        case xi::Job::NIN:
            choice = xi::Spell::IndiRegen;
            break;
        case xi::Job::GEO:
        default:
            break;
    }

    return choice;
}

auto CMobSpellContainer::GetBestAgainstTargetWeakness(CBattleEntity* PTarget, xi::Spell spellId) -> Maybe<xi::Spell>
{
    // Look up what the target has the _least resistance to_:
    // clang-format off
    std::vector<int16> resistances
    {
        PTarget->getMod(xi::Mod::FIRE_RES_RANK),
        PTarget->getMod(xi::Mod::ICE_RES_RANK),
        PTarget->getMod(xi::Mod::WIND_RES_RANK),
        PTarget->getMod(xi::Mod::EARTH_RES_RANK),
        PTarget->getMod(xi::Mod::THUNDER_RES_RANK),
        PTarget->getMod(xi::Mod::WATER_RES_RANK),
        PTarget->getMod(xi::Mod::LIGHT_RES_RANK),
        PTarget->getMod(xi::Mod::DARK_RES_RANK),
    };
    // clang-format on

    // XI: Forever Offline (2026-12-06, Discord Fishsticks, Kupo Nut: a BLM/WHM cast its support job's Banish on light-weak
    // monsters) the elements from the weakest up, equal ranks in the list's order (Fire first, as min_element took). Only
    // the elemental nukes count, and Banish only for a White Mage or Paladin main job (divine magic at a support job's skill
    // does next to nothing); Drain is not a nuke. When the weakest element has no spell the caster can cast, the next
    // weakest is tried.
    // clang-format off
    constexpr std::array<xi::SpellFamily, 8> families
    {
        xi::SpellFamily::Fire, xi::SpellFamily::Blizzard, xi::SpellFamily::Aero, xi::SpellFamily::Stone,
        xi::SpellFamily::Thunder, xi::SpellFamily::Water, xi::SpellFamily::Banish, xi::SpellFamily::None,
    };
    // clang-format on
    std::array<std::size_t, 8> order{ 0, 1, 2, 3, 4, 5, 6, 7 };
    std::ranges::stable_sort(order, [&resistances](const std::size_t a, const std::size_t b)
                             {
                                 return resistances[a] < resistances[b];
                             });

    // XI: Forever Offline (2026-12-10, Discord notsensible: BLM mates nuked Ifrit with Fire first) when the target's ranks
    // say nothing (all the same), its own element decides: the element that beats it first, its own last. And an element
    // the target absorbs always goes last.
    if (std::ranges::all_of(resistances, [&resistances](const int16 r) { return r == resistances[0]; }))
    {
        if (const auto* PMob = dynamic_cast<const CMobEntity*>(PTarget); PMob != nullptr && PMob->m_Element >= 1 && PMob->m_Element <= 8)
        {
            constexpr std::array<std::size_t, 8> beatenBy{ 5, 0, 1, 2, 3, 4, 7, 6 }; // Fire by Water, Ice by Fire, ... Light by Dark
            const std::size_t own  = PMob->m_Element - 1U;
            const std::size_t weak = beatenBy[own];
            std::ranges::stable_partition(order, [own](const std::size_t i) { return i != own; });
            std::ranges::stable_partition(order, [weak](const std::size_t i) { return i == weak; });
        }
    }
    std::ranges::stable_partition(order, [PTarget](const std::size_t i)
                                  {
                                      return ElementalAbsorption(PTarget, static_cast<xi::Element>(i + 1)) <= 0;
                                  });

    const auto divineMain = m_POwner->GetMJob() == xi::Job::WHM || m_POwner->GetMJob() == xi::Job::PLD;
    Maybe<xi::Spell> choice = std::nullopt;
    for (const auto index : order)
    {
        if (families[index] == xi::SpellFamily::None || (families[index] == xi::SpellFamily::Banish && !divineMain))
        {
            continue;
        }

        // the spell the rule names, when it is of this element: as before, it is cast as it is
        if (const CSpell* PNamed = spell::GetSpell(spellId); PNamed != nullptr && static_cast<std::size_t>(PNamed->getElement()) == index + 1)
        {
            return spellId;
        }

        choice = GetBestAvailable(families[index], PTarget);
        if (choice)
        {
            break;
        }
    }
    // XI: Forever Offline (2026-11-21, Tasou: level 16 Black Mage mates only ever cast Shock, or Paralyze with a White
    // Mage support job): the monster's weakest element may be one the caster has not learned yet (Thunder at 21, while
    // Valkurm crabs are weak to it), and "the best spell of no family" then picked an enfeeble. Fall back to the strongest
    // elemental nuke the caster does know (highest MP cost = highest tier) before anything else.
    if (!choice)
    {
        uint16 bestCost = 0;
        for (const auto family : { xi::SpellFamily::Thunder, xi::SpellFamily::Blizzard, xi::SpellFamily::Fire, xi::SpellFamily::Aero, xi::SpellFamily::Water, xi::SpellFamily::Stone })
        {
            const auto nuke = GetBestAvailable(family, PTarget);
            if (!nuke)
            {
                continue;
            }

            if (const CSpell* PSpell = spell::GetSpell(*nuke); PSpell != nullptr && PSpell->getMPCost() > bestCost)
            {
                bestCost = PSpell->getMPCost();
                choice   = nuke;
            }
        }
    }

    // If all else fails, just cast the best you have!
    if (!choice)
    {
        return GetBestAvailable(xi::SpellFamily::None, PTarget);
    }

    return choice;
}

auto CMobSpellContainer::EnSpellAgainstTargetWeakness(CBattleEntity* PTarget) -> Maybe<xi::Spell>
{
    // XI: Forever Offline (2026-12-06, R17): no enemy (a gambit between fights) -> no Enspell, instead of a null pointer read
    if (PTarget == nullptr)
    {
        return std::nullopt;
    }

    // Look up what the target has the _least resistance to_:
    // clang-format off
    std::vector<int16> resistances
    {
        PTarget->getMod(xi::Mod::FIRE_RES_RANK),
        PTarget->getMod(xi::Mod::ICE_RES_RANK),
        PTarget->getMod(xi::Mod::WIND_RES_RANK),
        PTarget->getMod(xi::Mod::EARTH_RES_RANK),
        PTarget->getMod(xi::Mod::THUNDER_RES_RANK),
        PTarget->getMod(xi::Mod::WATER_RES_RANK),
        PTarget->getMod(xi::Mod::LIGHT_RES_RANK),
        PTarget->getMod(xi::Mod::DARK_RES_RANK),
    };
    // clang-format on

    std::size_t weakestIndex = std::ranges::distance(resistances.begin(), std::ranges::min_element(resistances));

    // TODO: Figure this out properly:
    Maybe<xi::Spell> choice = std::nullopt;
    switch (static_cast<xi::Element>(weakestIndex + 1))
    {
        case xi::Element::Fire:
        {
            choice = GetBestAvailable(xi::SpellFamily::Enfire);
            break;
        }
        case xi::Element::Ice:
        {
            choice = GetBestAvailable(xi::SpellFamily::Enblizzard);
            break;
        }
        case xi::Element::Wind:
        {
            choice = GetBestAvailable(xi::SpellFamily::Enaero);
            break;
        }
        case xi::Element::Earth:
        {
            choice = GetBestAvailable(xi::SpellFamily::Enstone);
            break;
        }
        case xi::Element::Thunder:
        {
            choice = GetBestAvailable(xi::SpellFamily::Enthunder);
            break;
        }
        case xi::Element::Water:
        {
            choice = GetBestAvailable(xi::SpellFamily::Enwater);
            break;
        }
        default:
        {
            break;
        }
    }
    return choice;
}

auto CMobSpellContainer::StormDayAgainstTargetWeakness(CBattleEntity* PTarget) -> Maybe<xi::Spell>
{
    // Look up what the target has the _least resistance to_:
    // clang-format off
    std::vector<int16> resistances
    {
        PTarget->getMod(xi::Mod::FIRE_RES_RANK),
        PTarget->getMod(xi::Mod::ICE_RES_RANK),
        PTarget->getMod(xi::Mod::WIND_RES_RANK),
        PTarget->getMod(xi::Mod::EARTH_RES_RANK),
        PTarget->getMod(xi::Mod::THUNDER_RES_RANK),
        PTarget->getMod(xi::Mod::WATER_RES_RANK),
        PTarget->getMod(xi::Mod::LIGHT_RES_RANK),
        PTarget->getMod(xi::Mod::DARK_RES_RANK),
    };
    // clang-format on

    std::size_t weakestIndex = std::ranges::distance(resistances.begin(), std::ranges::min_element(resistances));

    // TODO: Figure this out properly:
    Maybe<xi::Spell> choice = std::nullopt;
    switch (static_cast<xi::Element>(weakestIndex + 1))
    {
        case xi::Element::Fire:
        {
            choice = GetBestAvailable(xi::SpellFamily::Firestorm);
            break;
        }
        case xi::Element::Ice:
        {
            choice = GetBestAvailable(xi::SpellFamily::Hailstorm);
            break;
        }
        case xi::Element::Wind:
        {
            choice = GetBestAvailable(xi::SpellFamily::Windstorm);
            break;
        }
        case xi::Element::Earth:
        {
            choice = GetBestAvailable(xi::SpellFamily::Sandstorm);
            break;
        }
        case xi::Element::Thunder:
        {
            choice = GetBestAvailable(xi::SpellFamily::Thunderstorm);
            break;
        }
        case xi::Element::Water:
        {
            choice = GetBestAvailable(xi::SpellFamily::Rainstorm);
            break;
        }
        case xi::Element::Light:
        {
            choice = GetBestAvailable(xi::SpellFamily::Aurorastorm);
            break;
        }
        case xi::Element::Dark:
        {
            choice = GetBestAvailable(xi::SpellFamily::Voidstorm);
            break;
        }
        default:
        {
            break;
        }
    }
    return choice;
}

auto CMobSpellContainer::HelixAgainstTargetWeakness(CBattleEntity* PTarget) -> Maybe<xi::Spell>
{
    // Look up what the target has the _least resistance to_:
    // clang-format off
    std::vector<int16> resistances
    {
        PTarget->getMod(xi::Mod::FIRE_RES_RANK),
        PTarget->getMod(xi::Mod::ICE_RES_RANK),
        PTarget->getMod(xi::Mod::WIND_RES_RANK),
        PTarget->getMod(xi::Mod::EARTH_RES_RANK),
        PTarget->getMod(xi::Mod::THUNDER_RES_RANK),
        PTarget->getMod(xi::Mod::WATER_RES_RANK),
        PTarget->getMod(xi::Mod::LIGHT_RES_RANK),
        PTarget->getMod(xi::Mod::DARK_RES_RANK),
    };
    // clang-format on

    std::size_t weakestIndex = std::ranges::distance(resistances.begin(), std::ranges::min_element(resistances));

    // TODO: Figure this out properly:
    Maybe<xi::Spell> choice = std::nullopt;
    switch (static_cast<xi::Element>(weakestIndex + 1))
    {
        case xi::Element::Fire:
        {
            choice = GetBestAvailable(xi::SpellFamily::Pyrohelix);
            break;
        }
        case xi::Element::Ice:
        {
            choice = GetBestAvailable(xi::SpellFamily::Cryohelix);
            break;
        }
        case xi::Element::Wind:
        {
            choice = GetBestAvailable(xi::SpellFamily::Anemohelix);
            break;
        }
        case xi::Element::Earth:
        {
            choice = GetBestAvailable(xi::SpellFamily::Geohelix);
            break;
        }
        case xi::Element::Thunder:
        {
            choice = GetBestAvailable(xi::SpellFamily::Ionohelix);
            break;
        }
        case xi::Element::Water:
        {
            choice = GetBestAvailable(xi::SpellFamily::Hydrohelix);
            break;
        }
        case xi::Element::Light:
        {
            choice = GetBestAvailable(xi::SpellFamily::Luminohelix);
            break;
        }
        case xi::Element::Dark:
        {
            choice = GetBestAvailable(xi::SpellFamily::Noctohelix);
            break;
        }
        default:
        {
            break;
        }
    }
    return choice;
}

auto CMobSpellContainer::GetStormDay() -> Maybe<xi::Spell>
{
    Maybe<xi::Spell> choice = std::nullopt;
    switch (battleutils::GetDayElement())
    {
        case xi::Element::Fire:
        {
            choice = GetBestAvailable(xi::SpellFamily::Firestorm);
            break;
        }
        case xi::Element::Ice:
        {
            choice = GetBestAvailable(xi::SpellFamily::Hailstorm);
            break;
        }
        case xi::Element::Wind:
        {
            choice = GetBestAvailable(xi::SpellFamily::Windstorm);
            break;
        }
        case xi::Element::Earth:
        {
            choice = GetBestAvailable(xi::SpellFamily::Sandstorm);
            break;
        }
        case xi::Element::Thunder:
        {
            choice = GetBestAvailable(xi::SpellFamily::Thunderstorm);
            break;
        }
        case xi::Element::Water:
        {
            choice = GetBestAvailable(xi::SpellFamily::Rainstorm);
            break;
        }
        case xi::Element::Light:
        {
            choice = GetBestAvailable(xi::SpellFamily::Aurorastorm);
            break;
        }
        case xi::Element::Dark:
        {
            choice = GetBestAvailable(xi::SpellFamily::Voidstorm);
            break;
        }
        default:
        {
            break;
        }
    }
    return choice;
}

auto CMobSpellContainer::GetHelixDay() -> Maybe<xi::Spell>
{
    Maybe<xi::Spell> choice = std::nullopt;
    switch (battleutils::GetDayElement())
    {
        case xi::Element::Fire:
        {
            choice = GetBestAvailable(xi::SpellFamily::Pyrohelix);
            break;
        }
        case xi::Element::Ice:
        {
            choice = GetBestAvailable(xi::SpellFamily::Cryohelix);
            break;
        }
        case xi::Element::Wind:
        {
            choice = GetBestAvailable(xi::SpellFamily::Anemohelix);
            break;
        }
        case xi::Element::Earth:
        {
            choice = GetBestAvailable(xi::SpellFamily::Geohelix);
            break;
        }
        case xi::Element::Thunder:
        {
            choice = GetBestAvailable(xi::SpellFamily::Ionohelix);
            break;
        }
        case xi::Element::Water:
        {
            choice = GetBestAvailable(xi::SpellFamily::Hydrohelix);
            break;
        }
        case xi::Element::Light:
        {
            choice = GetBestAvailable(xi::SpellFamily::Luminohelix);
            break;
        }
        case xi::Element::Dark:
        {
            choice = GetBestAvailable(xi::SpellFamily::Noctohelix);
            break;
        }
        default:
        {
            break;
        }
    }
    return choice;
}

auto CMobSpellContainer::HasSpells() const -> bool
{
    return m_hasSpells;
}

auto CMobSpellContainer::HasMPSpells() const -> bool
{
    const auto hasMPCost = [](xi::Spell spell)
    {
        return spell::GetSpell(spell)->hasMPCost();
    };

    return std::ranges::any_of(m_damageList, hasMPCost) || std::ranges::any_of(m_buffList, hasMPCost);
}

auto CMobSpellContainer::GetAggroSpell() -> Maybe<xi::Spell>
{
    // high chance to return ga spell
    if (HasGaSpells() && xirand::GetRandomNumber(100) < MobMod(xi::MobMod::GaChance))
    {
        return GetGaSpell();
    }

    // else to return damage spell
    return GetDamageSpell();
}

auto CMobSpellContainer::GetSpell() -> Maybe<xi::Spell>
{
    // prioritize curing if health low enough
    if (HasHealSpells() && m_POwner->GetHPP() <= MobMod(xi::MobMod::HpHealChance) &&
        xirand::GetRandomNumber(100) < MobMod(xi::MobMod::HealChance))
    {
        return GetHealSpell();
    }

    // almost always use na if I can
    if (HasNaSpells() && xirand::GetRandomNumber(100) < MobMod(xi::MobMod::NaChance))
    {
        // will return -1 if no proper na spell exists
        auto naSpell = GetNaSpell();
        if (naSpell)
        {
            return naSpell;
        }
    }

    // try something really destructive
    if (HasSevereSpells() && xirand::GetRandomNumber(100) < MobMod(xi::MobMod::SevereSpellChance))
    {
        return GetSevereSpell();
    }

    // try ga spell
    if (HasGaSpells() && xirand::GetRandomNumber(100) < MobMod(xi::MobMod::GaChance))
    {
        return GetGaSpell();
    }

    if (HasBuffSpells() && xirand::GetRandomNumber(100) < MobMod(xi::MobMod::BuffChance))
    {
        if (const auto maybeBuffSpell = GetBuffSpell(); maybeBuffSpell.has_value())
        {
            return maybeBuffSpell;
        }
    }

    // Grab whatever spell can be found
    // starting from damage spell
    if (HasDamageSpells())
    {
        // try damage spell
        return GetDamageSpell();
    }

    if (HasDebuffSpells())
    {
        return GetDebuffSpell();
    }

    if (HasBuffSpells())
    {
        if (const auto maybeBuffSpell = GetBuffSpell(); maybeBuffSpell.has_value())
        {
            return maybeBuffSpell;
        }
    }

    if (HasGaSpells())
    {
        return GetGaSpell();
    }

    if (HasHealSpells())
    {
        return GetHealSpell();
    }

    // Got no spells to use
    return {};
}

auto CMobSpellContainer::IsAnySpellAvailable() -> bool
{
    const auto isSpellAvailable = [&](auto spell) -> bool
    {
        return GetAvailable(spell).has_value();
    };

    const auto hasAvailableSpell = [&](const std::vector<xi::Spell>& list) -> bool
    {
        return std::ranges::any_of(list, isSpellAvailable);
    };

    const auto allLists = {
        std::cref(m_gaList),
        std::cref(m_damageList),
        std::cref(m_buffList),
        std::cref(m_debuffList),
        std::cref(m_healList),
        std::cref(m_naList),
        std::cref(m_raiseList),
        std::cref(m_severeList),
    };

    return std::ranges::any_of(allLists, hasAvailableSpell);
}

auto CMobSpellContainer::GetGaSpell() -> Maybe<xi::Spell>
{
    if (m_gaList.empty())
    {
        return {};
    }

    return m_gaList[xirand::GetRandomNumber(m_gaList.size())];
}

auto CMobSpellContainer::GetDamageSpell() -> Maybe<xi::Spell>
{
    if (m_damageList.empty())
    {
        return {};
    }

    return m_damageList[xirand::GetRandomNumber(m_damageList.size())];
}

namespace
{

auto targetLacksBuff(CBattleEntity* PTarget, const CSpell& spell) -> bool
{
    const auto statusEffect = spell.statusEffect();
    if (!statusEffect.has_value())
    {
        return true;
    }

    const auto* const PEffect = PTarget->StatusEffectContainer->GetStatusEffect(statusEffect.value());
    if (PEffect == nullptr)
    {
        return true;
    }

    // A tier of 0 on either side means the buff is considered already present.
    return spell.statusEffectTier() != 0 && PEffect->GetTier() != 0 && PEffect->GetTier() < spell.statusEffectTier();
}

} // namespace

// What buffs does the target have on them?
auto CMobSpellContainer::GetBuffSpellsFor(CBattleEntity* PTarget) -> std::vector<xi::Spell>
{
    std::vector<xi::Spell> missingBuffs;
    missingBuffs.reserve(m_buffList.size());
    for (const auto spellId : m_buffList)
    {
        const auto* const PSpell = spell::GetSpell(spellId);
        if (PSpell == nullptr || !GetAvailable(spellId).has_value())
        {
            continue;
        }

        if (PTarget != m_POwner && !PTarget->ValidTarget(m_POwner, PSpell->getValidTarget()))
        {
            continue;
        }

        if (targetLacksBuff(PTarget, *PSpell))
        {
            missingBuffs.emplace_back(spellId);
        }
    }

    return missingBuffs;
}

auto CMobSpellContainer::GetBuffSpell() -> Maybe<xi::Spell>
{
    // Buffs still active on the mob are skipped
    std::vector<xi::Spell> missingBuffs;
    missingBuffs.reserve(m_buffList.size());
    for (const auto spellId : m_buffList)
    {
        const auto statusEffect = spell::GetSpell(spellId)->statusEffect();
        if (!statusEffect.has_value() || !m_POwner->StatusEffectContainer->HasStatusEffect(statusEffect.value()))
        {
            missingBuffs.emplace_back(spellId);
        }
    }

    if (missingBuffs.empty())
    {
        return {};
    }

    return missingBuffs[xirand::GetRandomNumber(missingBuffs.size())];
}

auto CMobSpellContainer::GetDebuffSpell() -> Maybe<xi::Spell>
{
    if (m_debuffList.empty())
    {
        return {};
    }

    return m_debuffList[xirand::GetRandomNumber(m_debuffList.size())];
}

auto CMobSpellContainer::GetHealSpell() -> Maybe<xi::Spell>
{
    if (m_healList.empty())
    {
        return {};
    }

    return m_healList[xirand::GetRandomNumber(m_healList.size())];
}

auto CMobSpellContainer::GetNaSpell() -> Maybe<xi::Spell>
{
    if (m_naList.empty())
    {
        return {};
    }

    // paralyna
    if (HasNaSpell(xi::Spell::Paralyna) && m_POwner->StatusEffectContainer->HasStatusEffect(xi::StatusEffect::Paralysis))
    {
        return xi::Spell::Paralyna;
    }

    // cursna
    if (HasNaSpell(xi::Spell::Cursna) && m_POwner->StatusEffectContainer->HasStatusEffect({ xi::StatusEffect::CurseI, xi::StatusEffect::CurseIi }))
    {
        return xi::Spell::Cursna;
    }

    // erase
    if (HasNaSpell(xi::Spell::Erase) && m_POwner->StatusEffectContainer->HasStatusEffectByFlag(xi::StatusEffectFlag::Erasable))
    {
        return xi::Spell::Erase;
    }

    // blindna
    if (HasNaSpell(xi::Spell::Blindna) && m_POwner->StatusEffectContainer->HasStatusEffect(xi::StatusEffect::Blindness))
    {
        return xi::Spell::Blindna;
    }

    // poisona
    if (HasNaSpell(xi::Spell::Poisona) && m_POwner->StatusEffectContainer->HasStatusEffect(xi::StatusEffect::Poison))
    {
        return xi::Spell::Poisona;
    }

    // viruna? whatever ignore
    // silena ignore
    // stona ignore

    return {};
}

auto CMobSpellContainer::GetSevereSpell() -> Maybe<xi::Spell>
{
    if (m_severeList.empty())
    {
        return {};
    }

    return m_severeList[xirand::GetRandomNumber(m_severeList.size())];
}

auto CMobSpellContainer::HasGaSpells() const -> bool
{
    return !m_gaList.empty();
}

auto CMobSpellContainer::HasDamageSpells() const -> bool
{
    return !m_damageList.empty();
}

auto CMobSpellContainer::HasBuffSpells() const -> bool
{
    return !m_buffList.empty();
}

auto CMobSpellContainer::HasHealSpells() const -> bool
{
    return !m_healList.empty();
}

auto CMobSpellContainer::HasNaSpells() const -> bool
{
    return !m_naList.empty();
}

auto CMobSpellContainer::HasRaiseSpells() const -> bool
{
    return !m_raiseList.empty();
}

auto CMobSpellContainer::HasDebuffSpells() const -> bool
{
    return !m_debuffList.empty();
}

auto CMobSpellContainer::HasSevereSpells() const -> bool
{
    return !m_severeList.empty();
}

auto CMobSpellContainer::HasNaSpell(xi::Spell spellId) const -> bool
{
    return std::ranges::contains(m_naList, spellId);
}
