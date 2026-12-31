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

#include "gambits_container.h"
#include "gambits_cast_policy.h"
#include "gambits_reach.h"
#include "gambits_sata.h"
#include "gambits_support.h"
#include "squad_alliance.h"
#include "squad_alliance_on.h"
#include "squad_burst_pick.h"
#include "squad_cond_subject.h"
#include "squad_enemy_name.h"
#include "squad_enspell_pick.h"
#include "squad_fallen_target.h"
#include "squad_pact_rule.h"
#include "squad_party_role.h"
#include "squad_reaction.h"
#include "squad_roll_pick.h"
#include "squad_threat.h"
#include "squad_tp_rule.h"
#include "squad_weakness.h"
#include "trust_enmity_target.h"

#include "ability.h"
#include "ai/states/ability_state.h"
#include "ai/states/inactive_state.h"
#include "ai/states/magic_state.h"
#include "ai/states/mobskill_state.h"
#include "ai/states/petskill_state.h"
#include "ai/states/range_state.h"
#include "ai/states/weaponskill_state.h"
#include "alliance.h"
#include "common/settings.h"
#include "enmity_container.h"
#include "lua/luautils.h"
#include "mobskill.h"
#include "notoriety_container.h"
#include "party.h"
#include "recast_container.h"
#include "spell.h"
#include "utils/battleutils.h"
#include "weapon_skill.h"

#include "ai/controllers/player_controller.h"
#include "ai/controllers/trust_controller.h"

#include "packets/s2c/0x038_schedulor.h"
#include "zone.h"

#include <algorithm>
#include <ctime>
#include <unordered_map>

namespace gambits
{

namespace
{
// XI: Forever Offline (Bard song tiers): STATUS / NOT_STATUS. condition_arg = status effect id (low 16 bits) | tier << 16.
// Tier 0 = the effect at any tier (the argument every gambit had before, unchanged). A tier names one song of a song type:
// all Marches are the effect MARCH, Advancing March tier 1, Victory March tier 2 (enhancing_song.lua songPTable; the tier
// ApplyBardEffect keeps them apart by). Squad Rule Sets may give a tier only to song effects (squad_rulesets.lua).
auto HasStatusEffectTier(const CBattleEntity* target, uint32 arg) -> bool
{
    const auto effect = static_cast<xi::StatusEffect>(arg & 0xFFFF);
    const auto tier   = static_cast<uint16>(arg >> 16);
    if (tier == 0)
    {
        return target->StatusEffectContainer->HasStatusEffect(effect);
    }

    bool found = false;
    target->StatusEffectContainer->ForEachEffect([&](CStatusEffect& PEffect)
                                                 {
                                                     found = found || (PEffect.GetStatusID() == effect && PEffect.GetTier() == tier && !PEffect.isDeleted());
                                                 });
    return found;
}

// XI: Forever Offline (2026-12-08, "Refresh early"): the effect (and tier) of a status condition is on the target and every
// copy of it runs out within "within". A permanent effect (no duration) never does.
auto StatusRunsOutWithin(const CBattleEntity* target, uint32 arg, const timer::duration within) -> bool
{
    const auto effect = static_cast<xi::StatusEffect>(arg & 0xFFFF);
    const auto tier   = static_cast<uint16>(arg >> 16);
    const auto now    = timer::now();
    bool       found  = false;
    bool       lasts  = false;
    target->StatusEffectContainer->ForEachEffect([&](CStatusEffect& PEffect)
                                                 {
                                                     if (PEffect.GetStatusID() != effect || PEffect.isDeleted() || (tier != 0 && PEffect.GetTier() != tier))
                                                     {
                                                         return;
                                                     }

                                                     found               = true;
                                                     const auto duration = PEffect.GetDuration();
                                                     if (duration <= timer::duration::zero() || PEffect.GetStartTime() + duration - now > within)
                                                     {
                                                         lasts = true;
                                                     }
                                                 });
    return found && !lasts;
}

// XI: Forever Offline (2026-12-06, Discord PikaFox, R17) "Best Enspell for its weakness" (EN_MOB_WEAKNESS): the Enspell of
// the element the mate's enemy is weakest to, or nothing. Nothing without an enemy (between fights, in the support pass, the
// battle target is none: EnSpellAgainstTargetWeakness read its resistances through a null pointer), and nothing while that
// element's Enspell (I or II) is already on. Another element's Enspell is replaced (Enspells overwrite each other), so the
// rule needs no condition: "Self: Always -> Best Enspell for its weakness".
// (2026-12-16, Discord) with a fallback: the elements in order of the enemy's resistance, the first Enspell the mate can cast
// (squad_enspell_pick.h). Before, only the one best element was asked for: a mate that did not know that Enspell, or an
// enemy that resists Light or Dark least, got nothing. The engine's EnSpellAgainstTargetWeakness (trusts) is unchanged.
auto EnspellForWeakness(CBattleEntity* POwner, CMobSpellContainer* spells) -> Maybe<xi::Spell>
{
    CBattleEntity* PEnemy = POwner != nullptr ? POwner->GetBattleTarget() : nullptr;
    if (PEnemy == nullptr || spells == nullptr || POwner->StatusEffectContainer == nullptr)
    {
        return std::nullopt;
    }

    // Fire, Ice, Wind, Earth, Thunder, Water: the resistance mod, the Enspell family and its effects (I and II)
    static constexpr xi::Mod          kRank[squad::enspell::Elements]      = { xi::Mod::FIRE_RES_RANK, xi::Mod::ICE_RES_RANK, xi::Mod::WIND_RES_RANK,
                                                                               xi::Mod::EARTH_RES_RANK, xi::Mod::THUNDER_RES_RANK, xi::Mod::WATER_RES_RANK };
    static constexpr xi::SpellFamily  kFamily[squad::enspell::Elements]    = { xi::SpellFamily::Enfire, xi::SpellFamily::Enblizzard, xi::SpellFamily::Enaero,
                                                                               xi::SpellFamily::Enstone, xi::SpellFamily::Enthunder, xi::SpellFamily::Enwater };
    static constexpr xi::StatusEffect kEnspell[squad::enspell::Elements]   = { xi::StatusEffect::Enfire, xi::StatusEffect::Enblizzard, xi::StatusEffect::Enaero,
                                                                               xi::StatusEffect::Enstone, xi::StatusEffect::Enthunder, xi::StatusEffect::Enwater };
    static constexpr xi::StatusEffect kEnspellII[squad::enspell::Elements] = { xi::StatusEffect::EnfireIi, xi::StatusEffect::EnblizzardIi, xi::StatusEffect::EnaeroIi,
                                                                               xi::StatusEffect::EnstoneIi, xi::StatusEffect::EnthunderIi, xi::StatusEffect::EnwaterIi };

    std::array<int16, squad::enspell::Elements> ranks{};
    for (std::size_t i = 0; i < squad::enspell::Elements; ++i)
    {
        ranks[i] = PEnemy->getMod(kRank[i]);
    }

    std::array<Maybe<xi::Spell>, squad::enspell::Elements> best{}; // asked once per element
    // clang-format off
    const int element = squad::enspell::Pick(ranks,
        [&](const int i)
        {
            const auto e = static_cast<std::size_t>(i);
            return POwner->StatusEffectContainer->HasStatusEffect({ kEnspell[e], kEnspellII[e] });
        },
        [&](const int i)
        {
            const auto e = static_cast<std::size_t>(i);
            best[e]      = spells->GetBestAvailable(kFamily[e]);
            return best[e].has_value();
        });
    // clang-format on

    if (element < 0)
    {
        return std::nullopt;
    }

    return best[static_cast<std::size_t>(element)];
}

// XI: Forever Offline (job expansion): a skillchain effect's resonance. Before a skillchain forms (tier 0, an opening)
// the power packs the opening weapon skill's three properties, 4 bits each; once a skillchain has formed (tier > 0) the
// power is that skillchain's type (battleutils::GetSkillChainEffect). Reading a formed chain as three nibbles split
// Darkness II (16) into None + Transfixion (a light burst / a wrong closer).
auto resonanceOf(CStatusEffect* PSCEffect) -> std::list<xi::SkillchainType>
{
    std::list<xi::SkillchainType> out;
    if (PSCEffect == nullptr || PSCEffect->GetPower() == 0)
    {
        return out;
    }

    const uint16 power = PSCEffect->GetPower();
    if (PSCEffect->GetTier() > 0)
    {
        out.emplace_back(static_cast<xi::SkillchainType>(power));
        return out;
    }

    out.emplace_back(static_cast<xi::SkillchainType>(power & 0xF));
    out.emplace_back(static_cast<xi::SkillchainType>((power >> 4) & 0xF));
    out.emplace_back(static_cast<xi::SkillchainType>((power >> 8) & 0xF));
    return out;
}

auto propertiesOf(const TrustSkill_t& skill) -> std::list<xi::SkillchainType>
{
    return { static_cast<xi::SkillchainType>(skill.primary), static_cast<xi::SkillchainType>(skill.secondary), static_cast<xi::SkillchainType>(skill.tertiary) };
}

// the one weapon skill a rule names; 0 = the rule leaves the choice to the member ("Best"), or its action is none
auto ruleWeaponSkill(const Gambit_t& gambit) -> uint32
{
    if (gambit.actions.empty() || gambit.actions.front().reaction != G_REACTION::WS || gambit.actions.front().select != G_SELECT::SPECIFIC)
    {
        return 0;
    }

    return gambit.actions.front().select_arg;
}

// a row that closes: its first action is a weapon skill and it asks for an open skillchain, on any subject
auto ruleAsksToClose(const Gambit_t& gambit) -> bool
{
    return !gambit.actions.empty() && gambit.actions.front().reaction == G_REACTION::WS &&
           std::ranges::any_of(gambit.predicate_groups, [](const PredicateGroup_t& group)
                               {
                                   return std::ranges::any_of(group.predicates, [](const Predicate_t& predicate)
                                                              {
                                                                  return squad::condsubject::BaseOf(static_cast<uint16_t>(predicate.condition)) == static_cast<uint16_t>(G_CONDITION::SC_AVAILABLE);
                                                              });
                               });
}

// XI: Forever Offline (job expansion): how long after a skillchain forms a mate reacts to it with a magic burst. A burst
// lands whenever the effect is still on the target (xi.combat.magicBurst.getMagicBurstTier); the old 3 s came from the
// weapon skill chaining rule (GetSkillChainEffect), which stays 3 s for SC_AVAILABLE and the weapon skill triggers. With the
// 2-3 s evaluation cadence this gives a human-like 1-4 s before the cast starts.
constexpr auto MagicBurstReaction = std::chrono::seconds(1);
constexpr auto MagicBurstMargin   = std::chrono::milliseconds(500); // the spell must land this long before the window closes

// XI: Forever Offline (B3b, 2026-11-25): a rule a squad mate runs out of combat (gambits_support.h)
static_assert(gambits::support::TargetSelf == static_cast<uint16_t>(G_TARGET::SELF) && gambits::support::TargetParty == static_cast<uint16_t>(G_TARGET::PARTY) &&
              gambits::support::TargetMaster == static_cast<uint16_t>(G_TARGET::MASTER) && gambits::support::TargetTank == static_cast<uint16_t>(G_TARGET::TANK) &&
              gambits::support::TargetMelee == static_cast<uint16_t>(G_TARGET::MELEE) && gambits::support::TargetRanged == static_cast<uint16_t>(G_TARGET::RANGED) &&
              gambits::support::TargetCaster == static_cast<uint16_t>(G_TARGET::CASTER) &&
              gambits::support::TargetPartyLowestHpp == static_cast<uint16_t>(G_TARGET::PARTY_LOWEST_HPP) &&
              gambits::support::TargetHealer == static_cast<uint16_t>(G_TARGET::HEALER) &&
              gambits::support::TargetPartyFallen == static_cast<uint16_t>(G_TARGET::PARTY_FALLEN) &&
              gambits::support::TargetEnemyAdd == static_cast<uint16_t>(G_TARGET::ENEMY_ADD) &&
              gambits::support::TargetMainTank == static_cast<uint16_t>(G_TARGET::MAIN_TANK) &&
              gambits::support::TargetOffTank == static_cast<uint16_t>(G_TARGET::OFF_TANK));
// (alliances) squad_reaction.h IsReactionCondition names these by number
static_assert(squad::reaction::IsReactionCondition(static_cast<uint16_t>(G_CONDITION::ENEMY_WATCH)) &&
              squad::reaction::IsReactionCondition(static_cast<uint16_t>(G_CONDITION::READYING_MS_AOE)) &&
              squad::reaction::IsReactionCondition(static_cast<uint16_t>(G_CONDITION::CASTING_MA_AOE)) &&
              !squad::reaction::IsReactionCondition(static_cast<uint16_t>(G_CONDITION::NOT_FOUGHT)));
static_assert(gambits::support::ConditionStatus == static_cast<uint16_t>(G_CONDITION::STATUS) &&
              gambits::support::ConditionStatusFlag == static_cast<uint16_t>(G_CONDITION::STATUS_FLAG) &&
              gambits::support::ReactionMagic == static_cast<uint16_t>(G_REACTION::MA));
static_assert(gambits::support::ConditionHppLt == static_cast<uint16_t>(G_CONDITION::HPP_LT) &&
              gambits::support::ConditionHpMissing == static_cast<uint16_t>(G_CONDITION::HP_MISSING) &&
              gambits::support::ConditionPartyCount == static_cast<uint16_t>(G_CONDITION::PARTY_COUNT));

// XI: Forever Offline (F2): PARTY_COUNT counts the members within this reach of the mate (a party spell's casting range), and
// the filter value that means "asleep" (Sleep, Sleep II or Lullaby)
constexpr float  PartyCountReach  = 20.0f;
constexpr uint32 PartyCountAsleep = 0xFFFE;
// (2026-11-29) the filter range "below N% HP": PartyCountHpBelow + N, N 1-99 (squad_rulesets.lua R.HP_BELOW_FILTER)
constexpr uint32 PartyCountHpBelow = 0xF000;
static_assert(gambits::support::CountHpBelow == PartyCountHpBelow);

// XI: Forever Offline (F18): a rule marked "Wake to act" (it has the always-true WAKE condition)
auto IsWakeGambit(const Gambit_t& gambit) -> bool
{
    for (const auto& group : gambit.predicate_groups)
    {
        for (const auto& predicate : group.predicates)
        {
            if (squad::condsubject::BaseOf(static_cast<uint16_t>(predicate.condition)) == static_cast<uint16_t>(G_CONDITION::WAKE))
            {
                return true;
            }
        }
    }

    return false;
}

// XI: Forever Offline (2026-12-03): a rule that says "Out of combat" itself (the default WHM Protectra / Shellra)
auto IsOutOfCombatGambit(const Gambit_t& gambit) -> bool
{
    for (const auto& group : gambit.predicate_groups)
    {
        for (const auto& predicate : group.predicates)
        {
            // (2026-12-05) an "Also out of combat" rule waits the same way between fights
            const auto base = squad::condsubject::BaseOf(static_cast<uint16_t>(predicate.condition));
            if (base == static_cast<uint16_t>(G_CONDITION::OUT_OF_COMBAT) || base == static_cast<uint16_t>(G_CONDITION::ALSO_OUT_OF_COMBAT))
            {
                return true;
            }
        }
    }

    return false;
}

// XI: Forever Offline (2026-12-13): a Raise rule (gambits_support.h IsFallenRule)
auto IsFallenGambit(const Gambit_t& gambit) -> bool
{
    const auto magic = std::ranges::count_if(gambit.actions, [](const Action_t& action)
                                             {
                                                 return action.reaction == G_REACTION::MA;
                                             });
    return support::IsFallenRule(static_cast<uint16_t>(gambit.target_selector), static_cast<int>(gambit.actions.size()), static_cast<int>(magic));
}

// XI: Forever Offline (2026-12-17, the owner: "a rule that fires wins") the one switch: does a spell rule on a party member set off by
// low HP run for this member also while it sits, or stands without fighting itself (gambits_support.h IsHpCondition)? For a
// member of a player who uses plans (bots.lua xi.bots.restRules sets SQUAD_REST_RULES on those alone). Everybody else as in the
// release: its HP cures wait until it fights. "return true" here makes it the same for all
auto HpRulesAreSupport(const CBattleEntity* PMember) -> bool
{
    return PMember->GetLocalVar("SQUAD_REST_RULES") != 0;
}

// (2026-12-17) a member of a player who uses plans (the same mark): what the owner decided for plans alone. No hidden block on hate
// rules, "Party has a tank" means the Tank role and nothing else, sleeps on an add are tried again after resists
auto UsesPlans(const CBattleEntity* PMember) -> bool
{
    return PMember->GetLocalVar("SQUAD_REST_RULES") != 0;
}

// hpRules: HpRulesAreSupport of the member whose rule it is
auto IsSupportGambit(const Gambit_t& gambit, const bool hpRules) -> bool
{
    const auto ruleTarget = static_cast<uint16_t>(gambit.target_selector);
    bool       anyHp      = false;

    bool anyStatus   = false;
    bool outOfCombat = false;
    for (const auto& group : gambit.predicate_groups)
    {
        for (const auto& predicate : group.predicates)
        {
            // (F22) a condition with a subject counts by its base condition
            // (2026-11-29) OUT_OF_COMBAT marks a rule for that pass too (the default WHM Protectra / Shellra)
            const auto base = squad::condsubject::BaseOf(static_cast<uint16_t>(predicate.condition));
            // (2026-12-05) so does ALSO_OUT_OF_COMBAT ("Also out of combat": the rule runs in both)
            outOfCombat = outOfCombat || base == static_cast<uint16_t>(G_CONDITION::OUT_OF_COMBAT) ||
                          base == static_cast<uint16_t>(G_CONDITION::ALSO_OUT_OF_COMBAT);
            anyStatus       = anyStatus || support::IsStatusCondition(base) || outOfCombat;
            anyHp           = anyHp || support::IsHpCondition(static_cast<uint16_t>(predicate.condition), predicate.condition_arg, ruleTarget);
        }
    }

    int magic     = 0;
    int abilities = 0;
    for (const auto& action : gambit.actions)
    {
        magic += action.reaction == G_REACTION::MA ? 1 : 0;
        // (2026-11-30) a Blood Pact counts as an ability: an "Out of combat" pact rule (a Ward between fights) runs there too
        // (2026-12-03) so does "Use item" (a juice before the next pull)
        // (Gambits-only plan, phase 2c) so does a pet command (the automaton is called between fights)
        abilities += (action.reaction == G_REACTION::JA || action.reaction == G_REACTION::PACT || action.reaction == G_REACTION::ITEM ||
                      action.reaction == G_REACTION::PET) ? 1 : 0;
    }

    const auto target  = static_cast<uint16_t>(gambit.target_selector);
    const auto actions = static_cast<int>(gambit.actions.size());
    // (2026-11-30, Discord Cove) an "Out of combat" rule may also use job abilities there (Phantom Roll): gambits_support.h
    // (alliances, 2026-12-14) a spell rule on an add that says "Also out of combat": a sleeper standing back sleeps the adds too
    return support::IsFallenRule(target, actions, magic) || support::IsSupportRule(target, anyStatus || (hpRules && anyHp), actions, magic) ||
           support::IsOutOfCombatRule(target, outOfCombat, actions, magic, abilities) ||
           // (2026-12-14, soak S) only a row gated on a tactic (the Stock sleep rows: sleepadds): a player's older saved "Enemy add"
           // row with "Also out of combat" runs only in a fight, as before
           // (2026-12-17, audit 46) the Stock sleep rows carry no tactic any more: every such row with the tick, where alliances are on
           (support::IsAddOutOfCombatRule(target, outOfCombat, actions, magic) && (gambit.tactics_in != 0 || squad::alliance::SwitchedOn()));
}

// XI: Forever Offline (job expansion): a party role set for one character by the squad (local var SQUAD_ROLE: 1 tank,
// 2 melee, 3 caster, 4 ranged; 0 = by main job, as before). Only the squad sets it (!squad partyrole).
auto squadRole(CBattleEntity* PMember) -> uint32
{
    return PMember != nullptr ? PMember->GetLocalVar("SQUAD_ROLE") : 0;
}

// XI: Forever Offline (Gambits 0.3.3, Bard role targeting): the role bit of a role target (Gambit_t role_include /
// role_exclude), 0 for any other target
auto RoleBit(G_TARGET target) -> uint8
{
    switch (target)
    {
        case G_TARGET::TANK:
            return 1;
        case G_TARGET::MELEE:
            return 2;
        case G_TARGET::CASTER:
            return 4;
        case G_TARGET::RANGED:
            return 8;
        case G_TARGET::HEALER:
            return 16; // (2026-12-06) the party role Healer (squad_party_role.h: the 16 bit)
        default:
            return 0;
    }
}

auto nowSeconds() -> uint32
{
    return static_cast<uint32>(std::time(nullptr)); // (the epoch Lua's os.time() uses: squad.lua reads and writes these)
}

// XI: Forever Offline: map.TRUST_AOE_RANGE (settings/default/map.lua). 'retail' (the default) = a party area effect reaches
// only the members inside its radius, so the party rules below pick only members it can reach. 'extended' = the stock server
// (trusts and pets are always covered), where every rule keeps the reach it had before.
auto TrustAoeRetail() -> bool
{
    return settings::get<std::string>("map.TRUST_AOE_RANGE") != "extended";
}

// XI: Forever Offline (2026-11-28, Discord: the Ranger at the back never heard the songs) a squad Bard's buff songs (the
// Pianissimo kind) reach further than 10 yalms: scripts/combat/basic/magic_aoe.lua gives the song that radius, and the rules here
// count members out to it. (2026-12-05) 26 yalms, and a spell spreading around its caster (Protectra, the Bar spells, Cura ...)
// 20 (CBattleEntity::OnCastFinished): gambits_reach.h SquadAreaSpellRadius. Any other spell, a player's or another trust's: its own.
constexpr float kSquadSongReach = gambits::reach::SquadSongReach;

auto SquadSongRadius(const CBattleEntity* PCaster, const CSpell* PSpell) -> float
{
    const bool squadMate = battleutils::PlaysBySquadRules(PCaster); // (a squad mate or an engine-run bot)
    return gambits::reach::SquadAreaSpellRadius(squadMate, PSpell->getAOE() == xi::SpellAoe::Radial, PSpell->getSpellGroup() == xi::SpellGroup::Song,
                                                PSpell->getAOE() == xi::SpellAoe::Pianissimo, static_cast<uint16_t>(PSpell->getValidTarget()),
                                                PSpell->getRadius());
}

// XI: Forever Offline (2026-11-29, Discord "COR Range setting issue") a squad Corsair's rolls (the Phantom Roll and Double-Up
// recasts) reach kSquadSongReach like the songs: scripts/combat/basic/ability_aoe.lua gives them that radius. Any other ability: its own.
auto SquadRollRadius(const CBattleEntity* PCaster, const CAbility* PAbility) -> float
{
    const auto radius = static_cast<float>(PAbility->getRadius());
    if (!battleutils::PlaysBySquadRules(PCaster)) // (a squad mate or an engine-run bot)
    {
        return radius;
    }

    const auto* PRoll    = ability::GetAbility(xi::JobAbility::PhantomRoll);
    const auto* PDoubleUp = ability::GetAbility(xi::JobAbility::DoubleUp);
    const auto  recast   = PAbility->getRecastId();
    if ((PRoll != nullptr && recast == PRoll->getRecastId()) || (PDoubleUp != nullptr && recast == PDoubleUp->getRecastId()))
    {
        return std::max(radius, kSquadSongReach);
    }

    return radius;
}

// XI: Forever Offline (Squad healer range, see gambits_reach.h): the spell or ability a rule will use, when it is known
// before a target is chosen (a specific spell, or the best of a family), as the reach it gives the rule. A rule made only of
// spells, or only of job abilities, counts, and so does a support spell picked for its target (SQUAD_PICK); a spell picked
// against the target, a ranged attack or a mix gives no reach (the inherited 15). Songs and job abilities with an area only
// count when the area reach is retail (areaRetail).
auto RuleSpellReach(CBattleEntity* POwner, CMobSpellContainer* spells, const Gambit_t& gambit, const bool areaRetail) -> std::optional<reach::SpellReach>
{
    const Action_t* first       = nullptr;
    bool            allSpells   = true;
    bool            allAbility  = true;
    for (const auto& action : gambit.actions)
    {
        allSpells  = allSpells && action.reaction == G_REACTION::MA;
        allAbility = allAbility && action.reaction == G_REACTION::JA;
        if (!allSpells && !allAbility)
        {
            return std::nullopt;
        }

        if (first == nullptr)
        {
            first = &action; // (only the first spell of a rule is cast)
        }
    }

    if (first == nullptr)
    {
        return std::nullopt;
    }

    if (allAbility)
    {
        // A job ability used on oneself with an area (the Corsair rolls, Warcry ...): its radius is its reach
        if (!areaRetail || first->select != G_SELECT::SPECIFIC)
        {
            return std::nullopt;
        }

        const auto* PAbility = ability::GetAbility(static_cast<xi::JobAbility>(first->select_arg));
        return PAbility != nullptr ? reach::FromAbilityData(static_cast<uint16_t>(PAbility->getValidTarget()), SquadRollRadius(POwner, PAbility)) : std::nullopt;
    }

    if (spells == nullptr)
    {
        return std::nullopt;
    }

    Maybe<xi::Spell> spellId = std::nullopt;
    if (first->select == G_SELECT::SPECIFIC)
    {
        spellId = spells->GetAvailable(static_cast<xi::Spell>(first->select_arg));
    }
    else if (first->select == G_SELECT::HIGHEST)
    {
        spellId = spells->GetBestAvailable(static_cast<xi::SpellFamily>(first->select_arg));
    }
    else if (first->select == G_SELECT::SQUAD_PICK)
    {
        // (2026-12-26) Cure to fit, Remove ailment, Erase: the spell is picked for the target, but every candidate (the Cures, the
        // -na spells, Erase: squad_smart.lua) has the range of Cure. Without it a White Mage at its own 15 yalms healed nobody
        spellId = xi::Spell::Cure;
    }

    const CSpell* PSpell = spellId.has_value() ? spell::GetSpell(spellId.value()) : nullptr;
    if (PSpell == nullptr)
    {
        return std::nullopt;
    }

    // (a song fell back to the inherited 15 yalms in the stock server: it keeps that when the area reach is extended)
    if (!areaRetail && PSpell->getSpellGroup() == xi::SpellGroup::Song)
    {
        return std::nullopt;
    }

    // (2026-11-28) a squad Bard's buff songs reach kSquadSongReach (magic_aoe.lua widens them the same way)
    return reach::FromSpellData(static_cast<uint16_t>(PSpell->getValidTarget()), PSpell->getRange(), SquadSongRadius(POwner, PSpell));
}

// XI: Forever Offline (2026-12-13) the spell a Raise rule would cast now (its first spell, known before a target is chosen), or
// nullptr: not a spell on the dead, or none it can cast now
auto RuleRaiseSpell(CMobSpellContainer* spells, const Gambit_t& gambit) -> const CSpell*
{
    if (spells == nullptr || gambit.actions.empty() || gambit.actions.front().reaction != G_REACTION::MA)
    {
        return nullptr;
    }

    const auto&      action  = gambit.actions.front();
    Maybe<xi::Spell> spellId = std::nullopt;
    if (action.select == G_SELECT::SPECIFIC)
    {
        spellId = spells->GetAvailable(static_cast<xi::Spell>(action.select_arg));
    }
    else if (action.select == G_SELECT::HIGHEST)
    {
        spellId = spells->GetBestAvailable(static_cast<xi::SpellFamily>(action.select_arg));
    }

    const CSpell* PSpell = spellId.has_value() ? spell::GetSpell(spellId.value()) : nullptr;
    return PSpell != nullptr && (PSpell->getValidTarget() & xi::TargetType::PlayerDead) != xi::TargetType::None ? PSpell : nullptr;
}

// ... and how far it reaches a fallen member: what CMagicState::CanCastSpell allows this caster
auto RaiseReach(const CBattleEntity* POwner, const CBattleEntity* PFallen, const CSpell* PSpell) -> float
{
    const float range = battleutils::PlaysBySquadRules(POwner) ? reach::SquadSpellRange(PSpell->getRange()) : PSpell->getRange();
    return range + POwner->modelHitboxSize + PFallen->modelHitboxSize;
}

static_assert(reach::TargetSelf == static_cast<uint16_t>(xi::TargetType::Self) && reach::TargetPlayerParty == static_cast<uint16_t>(xi::TargetType::PlayerParty) &&
              reach::TargetEnemy == static_cast<uint16_t>(xi::TargetType::Enemy) &&
              reach::TargetPlayerPartyPianissimo == static_cast<uint16_t>(xi::TargetType::PlayerPartyPianissimo));

// ---------------------------------------------------------------------------------------------------------------------------
// XI: Forever Offline (alliances, 2026-12-13, squad_alliance.h): what a rule is, read from its action's data
// ---------------------------------------------------------------------------------------------------------------------------

// the spell a rule names before a target is chosen: the one spell, or any spell of the family (the first in the spell data:
// a family shares its targets and its kind). nullptr for a spell picked when the rule fires.
auto RuleSpellSample(const Action_t& action) -> CSpell*
{
    if (action.reaction != G_REACTION::MA)
    {
        return nullptr;
    }

    if (action.select == G_SELECT::SPECIFIC)
    {
        return spell::GetSpell(static_cast<xi::Spell>(action.select_arg));
    }

    if (action.select != G_SELECT::HIGHEST)
    {
        return nullptr;
    }

    static std::unordered_map<uint32, uint16> samples; // (family -> spell id, 0 = none; the spell data does not change while the server runs)
    const auto                                found = samples.find(action.select_arg);
    if (found != samples.end())
    {
        return spell::GetSpell(static_cast<xi::Spell>(found->second));
    }

    uint16 sample = 0;
    for (uint16 id = 1; id < MAX_SPELL_ID && sample == 0; ++id)
    {
        CSpell* PSpell = spell::GetSpell(static_cast<xi::Spell>(id));
        if (PSpell != nullptr && static_cast<uint32>(PSpell->getSpellFamily()) == action.select_arg)
        {
            sample = id;
        }
    }

    samples[action.select_arg] = sample;
    return spell::GetSpell(static_cast<xi::Spell>(sample));
}

// (2026-12-26) the kinds of a spell picked by squad_smart.lua (S.KIND there: select_arg = kind * 65536 + value) the engine knows apart
constexpr uint32 PickKindCleanse    = 2; // "Remove ailment"
constexpr uint32 PickKindBuffs      = 4; // "Keep buffs up"
constexpr uint32 PickKindWeaken     = 5; // "Weaken enemy"
constexpr uint32 PickKindBuffsEarly = 6; // "Keep buffs up" with Refresh early
constexpr uint32 PickKindCuragaFit  = 8; // "Curaga to fit"

auto PickKind(const uint32 arg) -> uint32
{
    return arg >> 16;
}

// (2026-12-26, Discord blitz) a "Remove ailment" rule that has Doom / Curse ticked (squad_smart.lua S.AILMENTS): a member with Doom is
// helped before the others. The members were looked at in party order, so a Paralysis on the first one went before it
auto DoomedFirst(const Gambit_t& gambit) -> bool
{
    constexpr uint32 CurseTick = 16;
    if (gambit.actions.empty())
    {
        return false;
    }

    const auto& first = gambit.actions.front();
    return first.reaction == G_REACTION::MA && first.select == G_SELECT::SQUAD_PICK && PickKind(first.select_arg) == PickKindCleanse &&
           (first.select_arg & CurseTick) != 0;
}

// "Weaken enemy": a spell picked for its target like the cures, but cast on a monster
auto PicksForEnemy(const Action_t& action) -> bool
{
    return action.reaction == G_REACTION::MA && action.select == G_SELECT::SQUAD_PICK && PickKind(action.select_arg) == PickKindWeaken;
}

// damage over time: Dia, Bio, Poison, the elemental ones (Burn ...), Requiem, the helixes
auto IsDotSpell(CSpell* PSpell) -> bool
{
    switch (PSpell->getSpellFamily())
    {
        case xi::SpellFamily::Dia:
        case xi::SpellFamily::Diaga:
        case xi::SpellFamily::Bio:
        case xi::SpellFamily::Poison:
        case xi::SpellFamily::Poisonga:
        case xi::SpellFamily::EleDot:
        case xi::SpellFamily::FoeRequiem:
        case xi::SpellFamily::Geohelix:
        case xi::SpellFamily::Hydrohelix:
        case xi::SpellFamily::Anemohelix:
        case xi::SpellFamily::Pyrohelix:
        case xi::SpellFamily::Cryohelix:
        case xi::SpellFamily::Ionohelix:
        case xi::SpellFamily::Noctohelix:
        case xi::SpellFamily::Luminohelix:
            return true;
        default:
            return false;
    }
}

auto IsSleepSpell(CSpell* PSpell) -> bool
{
    const auto family = PSpell->getSpellFamily();
    return family == xi::SpellFamily::Sleep || family == xi::SpellFamily::Sleepga || family == xi::SpellFamily::FoeLullaby ||
           family == xi::SpellFamily::HordeLullaby || PSpell->getID() == xi::Spell::Repose;
}

// (2026-12-14) the kind of a sleep spell, for the alliance-wide "cannot sleep it": Sleep and Sleepga are dark, Repose and the
// Lullabies light
auto SleepKindOf(CSpell* PSpell) -> squad::alliance::SleepKind
{
    const auto family = PSpell->getSpellFamily();
    if (family == xi::SpellFamily::Sleep || family == xi::SpellFamily::Sleepga)
    {
        return squad::alliance::SleepKind::Dark;
    }

    return squad::alliance::SleepKind::Light;
}

// (2026-12-17) can this kind of sleep never land on this monster? Its immunity flag, or a resistance rank of 11 or more (skeletons and
// such; less what an immunobreak took off), at which the spell always fails (scripts/combat/basic/magic_hit_rate.lua)
auto SleepNeverLands(CBattleEntity* PFoe, const squad::alliance::SleepKind kind) -> bool
{
    constexpr int16 NeverRank = 11;
    const bool      dark      = kind == squad::alliance::SleepKind::Dark;
    if (PFoe->hasImmunity(dark ? xi::Immunity::DarkSleep : xi::Immunity::LightSleep))
    {
        return true;
    }

    return PFoe->getMod(dark ? xi::Mod::DARK_SLEEP_RES_RANK : xi::Mod::LIGHT_SLEEP_RES_RANK) - PFoe->getMod(xi::Mod::SLEEP_IMMUNOBREAK) >= NeverRank;
}

// (2026-12-14, soak S) a spell that really hits an area: Sleep, Bind, Blind (Manifestation), the Cures and -na (Accession) and
// Diffusion spells carry an area kind with radius 0 and land on one target unless their job ability is up
auto IsRealAreaSpell(const CSpell* PSpell) -> bool
{
    if (PSpell == nullptr || PSpell->getRadius() <= 0.0f)
    {
        return false;
    }

    const auto aoe = PSpell->getAOE();
    return aoe == xi::SpellAoe::Radial || aoe == xi::SpellAoe::Conal || aoe == xi::SpellAoe::Pianissimo;
}

auto IsAsleep(const CBattleEntity* PEntity) -> bool
{
    return PEntity != nullptr &&
           PEntity->StatusEffectContainer->HasStatusEffect({ xi::StatusEffect::SleepI, xi::StatusEffect::SleepIi, xi::StatusEffect::Lullaby });
}

// a job's one-hour ability (the special recast, an hour long)
auto IsTwoHourAbility(const CAbility* PAbility) -> bool
{
    return PAbility != nullptr && (PAbility->getRecastId() == xi::Recast::Special || PAbility->getRecastId() == xi::Recast::Special2) &&
           PAbility->getRecastTime() >= std::chrono::minutes(30);
}

// the row category of a spell: an offensive spell is one that deals damage or damage over time; Flash is a hate spell;
// everything else (cures, buffs, Sleep, Stun, Silence, Dispel ...) is support or control
auto SpellCategory(CSpell* PSpell) -> squad::alliance::Category
{
    if (PSpell == nullptr || !PSpell->canTargetEnemy())
    {
        return squad::alliance::Category::Other;
    }

    if (PSpell->getID() == xi::Spell::Flash)
    {
        return squad::alliance::Category::Hate;
    }

    // (Gravity's data says it deals damage, by its message; it is control: a kiter's tool, never held with the nukes)
    if (PSpell->getSpellFamily() == xi::SpellFamily::Gravity)
    {
        return squad::alliance::Category::Other;
    }

    if (PSpell->dealsDamage() || IsDotSpell(PSpell))
    {
        return squad::alliance::Category::Magic;
    }

    return squad::alliance::Category::Other;
}

// the row category of a rule, from its first action (design 6.2). A weapon skill row is judged when its weapon skill is
// picked (a bow's or a gun's counts with the ranged attacks: CGambitsContainer::WeaponSkillHeld).
auto RuleCategory(const Gambit_t& gambit) -> squad::alliance::Category
{
    namespace al = squad::alliance;
    if (gambit.actions.empty())
    {
        return al::Category::Other;
    }

    const auto& action = gambit.actions.front();
    switch (action.reaction)
    {
        case G_REACTION::RATTACK:
        {
            return al::Category::Magic;
        }
        case G_REACTION::PET:
        {
            // (2 = Fight, gambits.lua ai.pet; a named command carries its choice above 16: squad_rulesets.lua R.petArg)
            if (action.select_arg % 16 == 2)
            {
                return al::Category::Melee;
            }

            return al::Category::Other;
        }
        case G_REACTION::PACT:
        {
            // (a Ward is support; a Rage, the Burst pact and the Weakness pacts are damage)
            const auto* PPact = ability::GetAbility(static_cast<xi::JobAbility>(action.select_arg));
            if (PPact != nullptr && PPact->getRecastId() == xi::Recast::BloodPactWard)
            {
                return al::Category::Other;
            }

            return al::Category::Magic;
        }
        case G_REACTION::MA:
        {
            if (action.select == G_SELECT::BEST_AGAINST_TARGET || action.select == G_SELECT::MB_ELEMENT || action.select == G_SELECT::BEST_AOE_WEAKNESS ||
                action.select == G_SELECT::HELIX_DAY || action.select == G_SELECT::HELIX_MOB_WEAKNESS)
            {
                return al::Category::Magic;
            }

            return SpellCategory(RuleSpellSample(action));
        }
        case G_REACTION::JA:
        {
            if (action.select != G_SELECT::SPECIFIC)
            {
                return al::Category::Other;
            }

            if (IsTwoHourAbility(ability::GetAbility(static_cast<xi::JobAbility>(action.select_arg))))
            {
                return al::Category::TwoHour;
            }

            switch (action.select_arg)
            {
                case std::to_underlying(xi::JobAbility::Provoke):
                case std::to_underlying(xi::JobAbility::ShieldBash):
                case std::to_underlying(xi::JobAbility::AnimatedFlourish):
                    return al::Category::Hate;
                case std::to_underlying(xi::JobAbility::Jump):
                case std::to_underlying(xi::JobAbility::HighJump):
                case std::to_underlying(xi::JobAbility::WeaponBash):
                case std::to_underlying(xi::JobAbility::ChiBlast):
                case std::to_underlying(xi::JobAbility::Quickstep):
                case std::to_underlying(xi::JobAbility::BoxStep):
                case std::to_underlying(xi::JobAbility::StutterStep):
                case std::to_underlying(xi::JobAbility::FeatherStep):
                    return al::Category::Melee;
                default:
                    break;
            }

            if (action.select_arg >= std::to_underlying(xi::JobAbility::FireShot) && action.select_arg <= std::to_underlying(xi::JobAbility::DarkShot))
            {
                return al::Category::Magic; // (Quick Draw)
            }

            return al::Category::Other;
        }
        default:
        {
            return al::Category::Other;
        }
    }
}

// The game data decides what may reach past the member's own party: a spell or ability whose targets include the alliance
// (the Cure family, Haste, Protect, Shell, the -na spells) or the dead (Raise). Anything else stays in its own party whatever
// the rule asks. A spell picked for its target (Cure to fit, Remove ailment, Erase) is checked when it is picked.
auto RuleScopeWide(const Gambit_t& gambit) -> bool
{
    if (gambit.actions.empty())
    {
        return false;
    }

    const auto wide = [](const xi::TargetType targets)
    {
        return (targets & (xi::TargetType::PlayerAlliance | xi::TargetType::PlayerDead)) != xi::TargetType::None;
    };

    const auto& action = gambit.actions.front();
    if (action.reaction == G_REACTION::MA)
    {
        if (action.select == G_SELECT::SQUAD_PICK)
        {
            return !PicksForEnemy(action);
        }

        const auto* PSpell = RuleSpellSample(action);
        return PSpell != nullptr && wide(PSpell->getValidTarget());
    }

    if (action.reaction == G_REACTION::JA && action.select == G_SELECT::SPECIFIC)
    {
        const auto* PAbility = ability::GetAbility(static_cast<xi::JobAbility>(action.select_arg));
        return PAbility != nullptr && wide(PAbility->getValidTarget());
    }

    return false;
}

// which list decides the order of an "in turn" rule: a two-hour by the 2hr role, a hate row by the tanks, a Raise by the
// raisers, a Sleep by the sleepers, anything else (a Stun, a Silence, a Flourish on what the enemy starts) by the stunners
auto RuleTurn(const Gambit_t& gambit) -> squad::alliance::Turn
{
    namespace al = squad::alliance;
    if (gambit.category == al::Category::TwoHour)
    {
        return al::Turn::TwoHour;
    }

    if (gambit.category == al::Category::Hate)
    {
        return al::Turn::Tank;
    }

    if (gambit.target_selector == G_TARGET::PARTY_FALLEN)
    {
        return al::Turn::Raise;
    }

    if (!gambit.actions.empty())
    {
        if (auto* PSpell = RuleSpellSample(gambit.actions.front()); PSpell != nullptr)
        {
            if ((PSpell->getValidTarget() & xi::TargetType::PlayerDead) != xi::TargetType::None)
            {
                return al::Turn::Raise;
            }

            if (IsSleepSpell(PSpell))
            {
                return al::Turn::Sleep;
            }
        }
    }

    return al::Turn::Stun;
}

} // namespace

auto PutsToSleep(CSpell* PSpell) -> bool
{
    return PSpell != nullptr && IsSleepSpell(PSpell);
}

// Return a new unique identifier for a gambit
auto CGambitsContainer::NewGambitIdentifier(const Gambit_t& gambit) const -> std::string
{
    return fmt::format("{}_{}_{}", gambits.size(), gambit.predicate_groups.size(), gambit.actions.size());
}

// Validate gambit before it's inserted into the gambit list
// Check levels, etc.
auto CGambitsContainer::AddGambit(const Gambit_t& gambit) -> std::string
{
    TracyZoneScoped;

    bool available = true;
    for (const auto& action : gambit.actions)
    {
        if (action.reaction == G_REACTION::MA && action.select == G_SELECT::SPECIFIC)
        {
            if (!spell::CanUseSpell(static_cast<CBattleEntity*>(POwner), static_cast<xi::Spell>(action.select_arg)))
            {
                available = false;
                break;
            }
        }
    }

    if (!available)
    {
        return "";
    }

    // Make a modifiable copy, assign a new identifier and store it
    Gambit_t stored   = gambit;
    stored.identifier = NewGambitIdentifier(stored);

    // XI: Forever Offline (Gambits 0.3.3, Bard role targeting): a role target may carry role filters in the target
    // argument's high byte (include bits 8-11, exclude bits 12-15). Only for TANK / MELEE / CASTER / RANGED; on any other
    // target the high byte is refused (the rule is not added) instead of being read as another target.
    // (2026-12-06, the owner) the role Healer too: include Healer = bit 6, exclude Healer = bit 7 of the low byte (target ids
    // stay below 64, so a saved rule never had them), and the target HEALER may carry filters as well.
    const auto raw = static_cast<uint16>(stored.target_selector);
    if (raw > 0x3F)
    {
        const auto base = static_cast<G_TARGET>(raw & 0x3F);
        if (base != G_TARGET::TANK && base != G_TARGET::MELEE && base != G_TARGET::CASTER && base != G_TARGET::RANGED &&
            base != G_TARGET::HEALER)
        {
            return "";
        }

        stored.target_selector = base;
        stored.role_include    = static_cast<uint8>(((raw >> 8) & 0x0F) | ((raw & 0x40) != 0 ? 16 : 0));
        stored.role_exclude    = static_cast<uint8>(((raw >> 12) & 0x0F) | ((raw & 0x80) != 0 ? 16 : 0));
    }

    // XI: Forever Offline (alliances, 2026-12-15) with alliances switched off a rule with an alliance target (40-49) or condition
    // (150-179) is refused, as the release refuses what it does not know: the Lua side refuses it first (squad_rulesets.lua
    // R.allianceProblem); this is the engine's own check
    {
        std::vector<uint16_t> conditions;
        for (const auto& group : stored.predicate_groups)
        {
            for (const auto& predicate : group.predicates)
            {
                conditions.push_back(static_cast<uint16_t>(predicate.condition));
            }
        }

        if (squad::alliance::RuleRefused(static_cast<uint16_t>(stored.target_selector), conditions, squad::alliance::SwitchedOn()))
        {
            return "";
        }
    }

    // XI: Forever Offline (alliances, 2026-12-13): the rule's own settings come as marks among its conditions (RULE_SCOPE,
    // TACTIC_IN, TACTIC_NOT, IN_TURN, FREE_TWO_HOUR). They are taken out here and kept on the rule, so a rule out of play is
    // skipped before any condition is read. What the action is (its category, whether its data reaches past the member's own
    // party) is worked out once, now.
    // (2026-12-15) a group that held only marks is dropped; a group that came empty stays, as before (the rule never fires)
    std::vector<bool> hadAny;
    for (auto& group : stored.predicate_groups)
    {
        hadAny.push_back(!group.predicates.empty());
        std::erase_if(group.predicates, [&stored](const Predicate_t& predicate)
                      {
                          switch (predicate.condition)
                          {
                              case G_CONDITION::RULE_SCOPE:
                                  stored.scope = static_cast<uint8>(squad::alliance::ScopeOf(predicate.condition_arg));
                                  return true;
                              case G_CONDITION::TACTIC_IN:
                                  stored.tactics_in |= predicate.condition_arg;
                                  return true;
                              case G_CONDITION::TACTIC_NOT:
                                  stored.tactics_not |= predicate.condition_arg;
                                  return true;
                              case G_CONDITION::IN_TURN:
                                  stored.in_turn = true;
                                  return true;
                              case G_CONDITION::FREE_TWO_HOUR:
                                  stored.free_two_hour = true;
                                  return true;
                              default:
                                  return false;
                          }
                      });
    }

    squad::alliance::DropEmptiedGroups(stored.predicate_groups, hadAny);
    stored.category   = RuleCategory(stored);
    stored.damage_two_hour = stored.category == squad::alliance::Category::TwoHour && squad::alliance::IsDamageTwoHour(stored.actions.front().select_arg);
    stored.scope_wide = RuleScopeWide(stored);
    gambits.emplace_back(std::move(stored));
    m_wsRuleFlags = -1;
    return gambits.back().identifier;
}

// XI: Forever Offline (2026-12-14, gear swaps for squads): see Gambit_t::gear_set
auto CGambitsContainer::SetGearSet(const std::string& id, const uint16 gearSet) -> bool
{
    for (auto& gambit : gambits)
    {
        if (gambit.identifier == id)
        {
            gambit.gear_set = gearSet;
            return true;
        }
    }

    return false;
}

namespace
{

// XI: Forever Offline (2026-12-14, gear swaps): while a rule that names a gear set runs its actions, the set's number is in
// the owner's local var GAMBIT_GEAR_SET; it is cleared however the scope is left, so no later action reads a stale number.
struct GearSetScope
{
    CBattleEntity* PEntity;
    bool           on;

    GearSetScope(CBattleEntity* PEntityIn, const uint16 gearSet)
    : PEntity(PEntityIn)
    , on(gearSet != 0 && PEntityIn != nullptr)
    {
        if (on)
        {
            PEntity->SetLocalVar("GAMBIT_GEAR_SET", gearSet);
        }
    }

    ~GearSetScope()
    {
        if (on)
        {
            PEntity->SetLocalVar("GAMBIT_GEAR_SET", 0);
        }
    }

    GearSetScope(const GearSetScope&)                    = delete;
    auto operator=(const GearSetScope&) -> GearSetScope& = delete;
};

// does the rule have this condition, on any subject?
auto hasCondition(const Gambit_t& gambit, const G_CONDITION condition) -> bool
{
    return std::ranges::any_of(gambit.predicate_groups, [condition](const PredicateGroup_t& group)
                               {
                                   return std::ranges::any_of(group.predicates, [condition](const Predicate_t& predicate)
                                                              {
                                                                  return squad::condsubject::BaseOf(static_cast<uint16_t>(predicate.condition)) == static_cast<uint16_t>(condition);
                                                              });
                               });
}

// the window of a rule's TIMER condition: one for each party member the rule looks at, one (0) for every monster together and
// for an action that reaches the whole party at once
auto timerKey(const Gambit_t& gambit, const CBattleEntity* PSubject) -> std::string
{
    uint32 member = 0;
    if (PSubject != nullptr && PSubject->objtype != TYPE_MOB)
    {
        member = PSubject->id;
    }

    return fmt::format("{}:{}", gambit.identifier, member);
}

} // namespace

void CGambitsContainer::RemoveGambit(const std::string& id)
{
    std::erase_if(gambits,
                  [&id](const Gambit_t& gambit)
                  {
                      return gambit.identifier == id;
                  });
    m_wsRuleFlags = -1;

    const auto prefix = fmt::format("{}:", id);
    std::erase_if(m_timerConditionLastTrigger, [&](const auto& kv)
                  {
                      return kv.first.starts_with(prefix);
                  });
}

// The rule acted: its TIMER condition ("every n seconds") counts from now, for this member or (nullptr, a monster) for all.
// A spell has only begun here: it counts from the end of the cast (CastFinished), so one that is interrupted uses up nothing.
void CGambitsContainer::StartTimer(const Gambit_t& gambit, const CBattleEntity* PSubject)
{
    if (!hasCondition(gambit, G_CONDITION::TIMER))
    {
        return;
    }

    if (POwner->PAI->IsCurrentState<CMagicState>())
    {
        m_timerOfCast = { static_cast<CMagicState*>(POwner->PAI->GetCurrentState())->GetSpell()->getID(), timerKey(gambit, PSubject) };
        return;
    }

    m_timerConditionLastTrigger.insert_or_assign(timerKey(gambit, PSubject), timer::now());
}

// XI: Forever Offline (2026-12-26) the area spell a rule walked in for has started (IGambitsHost::StartedStepIn): the rule acted now,
// so its wait and its TIMER count from here. Before, neither started and the rule could cast the same spell again at once.
void CGambitsContainer::SteppedCastStarted(const timer::time_point tick)
{
    const std::string id = std::exchange(m_steppedRule, {});
    if (id.empty())
    {
        return;
    }

    for (auto& gambit : gambits)
    {
        if (gambit.identifier == id)
        {
            if (gambit.retry_delay != 0)
            {
                gambit.last_used = tick;
            }

            StartTimer(gambit, nullptr); // (an area action: the whole party had it)
            gambit.NoteUsed(tick, POwner->getName());
            return;
        }
    }
}

// XI: Forever Offline (2026-12-26) the monster its conditions about "the enemy" read: the one it fights, or in the wake pass (it rests
// and has no target of its own) the fight's
auto CGambitsContainer::CombatEnemy() const -> CBattleEntity*
{
    if (auto* PEnemy = POwner->GetBattleTarget(); PEnemy != nullptr)
    {
        return PEnemy;
    }

    return WakeTarget != nullptr && WakeTarget->isAlive() ? WakeTarget : nullptr;
}

void CGambitsContainer::CastFinished(const xi::Spell spell)
{
    if (m_timerOfCast && m_timerOfCast->first == spell)
    {
        m_timerConditionLastTrigger.insert_or_assign(m_timerOfCast->second, timer::now());
    }

    m_timerOfCast.reset();
}

void CGambitsContainer::RemoveAllGambits()
{
    gambits.clear();
    m_wsRuleFlags = -1;
    m_timerConditionLastTrigger.clear();
    m_timerOfCast.reset();
    m_steppedRule.clear();
    m_AreaGuard.Clear();
    m_sataFollowUp    = false; // (XI: Forever Offline: a new set of rules starts without a pending weapon skill)
    m_sataAwaitWs     = false;
    m_sataHeldOpening = {};
    m_sataReqAbility  = 0; // (final batch: no request of the old rules is completed by the new ones)
    m_sataReqClean    = false;
    m_sataUsedAbility = 0;
    ReleaseHolds(true); // (alliances, review E4: a hold standing now ends with the rules; nothing while none stands)
}

// XI: Forever Offline (2026-12-13, gambits_rule_note.h) why a rule's action cannot start now, worked out when it is asked for
auto CGambitsContainer::NoteDetail(const Gambit_t& gambit) -> note::Detail
{
    if (gambit.actions.empty())
    {
        return note::Detail::None;
    }

    const auto& action = gambit.actions.front();
    if (action.reaction == G_REACTION::WS)
    {
        return POwner->health.tp < 1000 ? note::Detail::Tp : note::Detail::None;
    }

    if (action.select != G_SELECT::SPECIFIC)
    {
        return note::Detail::None; // (a spell picked from several: no single reason to name)
    }

    if (action.reaction == G_REACTION::JA)
    {
        const auto abilityId = static_cast<uint16>(action.select_arg);
        if (m_Host->HasAbilityRecast(abilityId))
        {
            return note::Detail::Recast;
        }

        const bool sata = abilityId == std::to_underlying(xi::JobAbility::SneakAttack) || abilityId == std::to_underlying(xi::JobAbility::TrickAttack);
        return sata && POwner->GetLocalVar("SQUAD_SATA_MANAGED") != 0 ? note::Detail::Prepare : note::Detail::None;
    }

    if (action.reaction == G_REACTION::MA)
    {
        const auto spellId = static_cast<xi::Spell>(action.select_arg);
        if (Spells() == nullptr || spell::GetSpell(spellId) == nullptr || Spells()->GetAvailable(spellId).has_value())
        {
            return note::Detail::None;
        }

        // (CMobSpellContainer::GetAvailable refuses a spell for one of these two)
        return POwner->PRecastContainer->Has(xi::RecastType::Magic, static_cast<xi::Recast>(spellId)) ? note::Detail::Recast : note::Detail::Mp;
    }

    return note::Detail::None;
}

// XI: Forever Offline (2026-12-13) every rule's state now, for the Gambits editor. Read only: nothing is checked again, so a
// "once every n seconds" condition or a random one is not used up by somebody looking.
auto CGambitsContainer::RuleReports() -> std::vector<RuleReport_t>
{
    const auto now   = timer::now();
    const auto since = [now](const timer::time_point when) -> uint32
    {
        return now > when ? static_cast<uint32>(timer::count_seconds(now - when)) : 0;
    };

    std::vector<RuleReport_t> reports;
    reports.reserve(gambits.size());
    for (const auto& gambit : gambits)
    {
        RuleReport_t report;
        report.identifier = gambit.identifier;
        report.reason     = gambit.note_reason;
        if (report.reason != note::Reason::NotLooked)
        {
            report.checkedSeconds = since(gambit.note_checked);
        }

        if (report.reason == note::Reason::Condition)
        {
            report.group = gambit.note_group;
        }

        if (report.reason == note::Reason::NotReady || report.reason == note::Reason::Refused || report.reason == note::Reason::Turn)
        {
            report.detail = NoteDetail(gambit);
        }

        if (gambit.note_used != timer::time_point{})
        {
            report.usedSeconds = since(gambit.note_used);
            report.target      = gambit.note_target;
        }

        const auto ready = gambit.last_used + std::chrono::seconds(gambit.retry_delay);
        if (gambit.retry_delay != 0 && now < ready)
        {
            report.waitSeconds = static_cast<uint32>(timer::count_seconds(ready - now)) + 1;
        }

        reports.emplace_back(std::move(report));
    }

    return reports;
}

// XI: Forever Offline (2026-11-30, squad_reaction.h): true while the mate's own target is casting, readying a TP move or weapon
// skill, or using an ability, the mate has a rule that reacts to that, and the mate has not acted since that enemy action began
auto CGambitsContainer::ReactionPassDue(const bool busy) -> bool
{
    namespace rx = squad::reaction;
    const bool squadMate = m_Host->SquadRules();
    auto*      PTarget   = POwner->GetBattleTarget();
    uintptr_t  actionKey = 0;
    if (squadMate && PTarget != nullptr && PTarget->PAI != nullptr &&
        (PTarget->PAI->IsCurrentState<CMagicState>() || PTarget->PAI->IsCurrentState<CMobSkillState>() ||
         PTarget->PAI->IsCurrentState<CWeaponSkillState>() || PTarget->PAI->IsCurrentState<CAbilityState>()))
    {
        actionKey = reinterpret_cast<uintptr_t>(PTarget->PAI->GetCurrentState()); // (one state object per enemy action)
    }

    // (no enemy action now: forget the last one, so a new action whose state object reuses the old address still counts)
    m_reactionKey = actionKey == 0 ? 0 : rx::DoneKeyAfter(busy, actionKey, m_reactionKey);
    if (actionKey == 0 || busy)
    {
        return false;
    }

    // (2026-12-14, soak S) only rules in play count: a Stock Stun row gated out in a single party (READYING_MS_AOE) ran the
    // member's rules every tick at each enemy action, which no rule of it could answer
    namespace al         = squad::alliance;
    const auto ally      = ReadAlly();
    bool hasReactionRule = false;
    for (const auto& gambit : gambits)
    {
        if (!al::InPlay(gambit.tactics_in, gambit.tactics_not, ally.tactics) || al::Held(gambit.category, ally.gates, gambit.free_two_hour, gambit.damage_two_hour))
        {
            continue;
        }

        for (const auto& group : gambit.predicate_groups)
        {
            for (const auto& predicate : group.predicates)
            {
                hasReactionRule = hasReactionRule ||
                                  rx::IsReactionCondition(squad::condsubject::BaseOf(static_cast<uint16_t>(predicate.condition)));
            }
        }
    }

    return rx::EarlyPassDue(squadMate, hasReactionRule, actionKey, m_reactionKey);
}

auto CGambitsContainer::Tick(timer::time_point tick, const bool supportOnlyIn, const bool wakeOnly) -> Task<void>
{
    TracyZoneScoped;

    // (F18) resting in a fight works like the support pass for everything but the rule filter: no weapon skills, no SA/TA
    const bool supportOnly = supportOnlyIn || wakeOnly;

    auto* controller      = m_Host.get();
    uint8 currentPartyPos = controller->GetPartyPosition();
    auto  position_offset = static_cast<std::chrono::milliseconds>(currentPartyPos * 100);

    const bool busy = POwner->PAI->IsCurrentState<CAbilityState>() || POwner->PAI->IsCurrentState<CRangeState>() ||
                      POwner->PAI->IsCurrentState<CMagicState>() || POwner->PAI->IsCurrentState<CWeaponSkillState>() ||
                      POwner->PAI->IsCurrentState<CMobSkillState>() || POwner->PAI->IsCurrentState<CPetSkillState>();

    // XI: Forever Offline (squad SA/TA before a weapon skill, gambits_sata.h): right after a paired Sneak/Trick Attack the
    // weapon skill is tried on every tick until it goes or the window closes, not on the rules' 2-3 s cadence. Only the
    // weapon skill: the rules keep their cadence. Armed only for squad mates whose Rule Set pairs the two.
    // (B3b: none of this out of combat: the support pass below runs only the support rules)
    // (2026-12-08) the normal attacks paused for a paired Sneak/Trick Attack come back once its weapon skill is no longer
    // pending, and in any case after sata::AttackPauseMs
    // (2026-12-21, Discord Jaymz "SATA WS") a weapon skill asked for counts as pending until its state is seen, or the effect is gone
    if (m_sataAwaitWs &&
        sata::WeaponSkillAwaitOver(true, POwner->PAI->IsCurrentState<CWeaponSkillState>(),
                                   POwner->StatusEffectContainer->HasStatusEffect({ xi::StatusEffect::SneakAttack, xi::StatusEffect::TrickAttack })))
    {
        m_sataAwaitWs = false;
    }
    ResumeAttacksAfterSata(tick);
    ApplyHolds(); // (alliances) "hold melee" and kiting: no normal attacks, without disengaging

    if (m_sataFollowUp && !supportOnly)
    {
        const bool hasEffect = POwner->StatusEffectContainer->HasStatusEffect({ xi::StatusEffect::SneakAttack, xi::StatusEffect::TrickAttack });
        // (stunned, asleep ...: the weapon skill would be refused, and the engine-trigger path reports a refused weapon
        //  skill as used - so wait, within the window, instead of trying)
        // (2026-11-23, final batch I-C) except on the paired ability's last tick: its animation is over and the state would end
        // in this tick's state update, which resumes the attack state and lets it swing in the same tick - using the effect
        // before the weapon skill (DEV log). A completed ability state may be replaced (CAbilityState::CanChangeState), so the
        // weapon skill starts now, through the usual path; if it cannot (window, range), nothing changes.
        const bool locked = (busy && !SataAbilityEndsThisTick(tick)) || POwner->PAI->IsCurrentState<CInactiveState>();

        // (2026-12-14) a character: the other of the two a moment after the first has acted, not after its whole animation
        if (locked && SataStackDue() && TryStackSata(tick))
        {
            co_return;
        }

        switch (sata::NextFollowUp(true, tick > m_sataFollowUpUntil, locked, hasEffect, static_cast<uint16>(POwner->health.tp)))
        {
            case sata::FollowUp::TryWeaponSkill:
                // (2026-12-08, Discord Tetsu) Sneak Attack + Trick Attack: the other of the two first, when it can be used
                // now; the weapon skill then follows that one (this same case, a moment later)
                if (TryStackSata(tick))
                {
                    co_return;
                }

                // (owner, 2026-12-07) weapon skills by rules: the first weapon skill rule that holds now, not the old settings
                if (WeaponSkillsByRules() ? RuleWeaponSkillNow(true) : TryTrustSkill())
                {
                    WithdrawSataAfterWeaponSkill(POwner->GetBattleTarget()); // (R: only if the effect is not on)
                    m_sataFollowUp = false;
                    // (2026-12-21, Discord Jaymz "SATA WS") asked for is not started: a character's request can be reported as
                    // used before its state is entered, and a swing came in between. The pause ends once the state is seen
                    // (top of Tick), the effect is gone, or after sata::AttackPauseMs.
                    m_sataAwaitWs = true;
                    ResumeAttacksAfterSata(tick);
                    m_lastAction   = tick + static_cast<std::chrono::milliseconds>(xirand::GetRandomNumber(2000, 3000));
                    co_return;
                }
                break; // (not yet: range, target ...; the usual cadence below may still act this tick)
            case sata::FollowUp::Expire:
                m_sataFollowUp = false;
                ResumeAttacksAfterSata(tick);
                // (2026-11-23, final batch I-C fallback) the effect is not there (paralyzed, or a hit used it): the closing
                // weapon skill is tried now, not on the next rules pass, so a late use that fails still closes in time
                // (closer openings only: At TP and other paired uses keep the rules pass, as before)
                if (sata::CloseAfterLostEffect(tick > m_sataFollowUpUntil, locked, hasEffect, static_cast<uint16>(POwner->health.tp)) &&
                    CloserOpening(POwner->GetBattleTarget()).has_value() && (WeaponSkillsByRules() ? RuleWeaponSkillNow(true) : TryTrustSkill()))
                {
                    WithdrawSataAfterWeaponSkill(POwner->GetBattleTarget());
                    m_lastAction = tick + static_cast<std::chrono::milliseconds>(xirand::GetRandomNumber(2000, 3000));
                    co_return;
                }
                break;
            case sata::FollowUp::Wait:
            case sata::FollowUp::None:
                break;
        }
    }

    // (2026-11-23, final batch I-B) the rule's own request for this opening is completed on the tick the thief is in position,
    // not on the next 2-3 s rules pass (TryUseSataWhenReady checks everything again; a no-op for everyone else)
    if (!supportOnly && TryUseSataWhenReady(tick, busy))
    {
        co_return;
    }

    // XI: Forever Offline (2026-11-30, squad_reaction.h) while the mate's target casts / readies a move / uses an ability and a
    // rule reacts to that, the rules run on every tick (until the mate acts), not only at the 2-3 s cadence
    // (2026-12-14) and once when a skillchain window opens that its Sneak / Trick Attack rule may close
    if ((tick + position_offset) < m_lastAction && (supportOnly || (!ReactionPassDue(busy) && !SataClosePassDue(busy))))
    {
        co_return;
    }

    // TODO: Is this necessary?
    // Not already doing something
    if (busy)
    {
        co_return;
    }

    // XI: Forever Offline (2026-11-28, Discord: "a party-chat request waits while the rules keep acting first") a squad mate's
    // request from the player found it busy: squad_requests.lua sets SQUAD_REQ_HOLD (os.time() epoch seconds) a few seconds
    // ahead and renews it each second while the request waits, so the rules start nothing new and the request gets the next
    // free moment. It runs out by itself; 0 (every other trust) changes nothing.
    if (POwner->GetLocalVar("SQUAD_REQ_HOLD") > nowSeconds() && m_Host->SquadRules())
    {
        co_return;
    }

    auto random_offset = static_cast<std::chrono::milliseconds>(xirand::GetRandomNumber(2000, 3000));
    m_lastAction       = tick + random_offset;

    // Deal with TP skills before any gambits
    // TODO: Should this be its own special gambit?
    // XI: Forever Offline (2026-12-04, Discord Jaymz, squad_tp_rule.h) a squad mate's rule that reads its own TP (Self: TP >= 1000
    // -> Berserk) and could act now holds the weapon skill for this pass, so the rules run first; at most MaxHoldSeconds in a row
    bool tpRuleHold = false;
    if (!supportOnly && POwner->health.tp >= 1000 && m_Host->SquadRules())
    {
        const uint32 now   = nowSeconds();
        const uint32 since = POwner->GetLocalVar("SQUAD_TPRULE_HOLD");
        const bool   ready = TpRuleReady(tick);
        tpRuleHold         = squad::tprule::HoldsWeaponSkill(ready, since, now);
        POwner->SetLocalVar("SQUAD_TPRULE_HOLD", ready ? (since == 0 ? now : since) : 0);
    }
    else if (POwner->GetLocalVar("SQUAD_TPRULE_HOLD") != 0)
    {
        POwner->SetLocalVar("SQUAD_TPRULE_HOLD", 0);
    }

    // XI: Forever Offline: a script can hold the stock weapon skills (trust_hold.h); the gambits below still run
    // XI: Forever Offline (Gambits-only plan, phase 2b): with weapon skill rows in its rules, the rules decide (below)
    // (owner, 2026-12-07: weapon skills only by rules) also with a Rule Set that holds no weapon skill row: it then uses none
    if (!supportOnly && !tpRuleHold && POwner->health.tp >= 1000 && !WeaponSkillsByRules() &&
        !controller->ScriptHolds(trust_hold::HoldWeaponSkill) && TryTrustSkill())
    {
        WithdrawSataAfterWeaponSkill(POwner->GetBattleTarget()); // (2026-11-23, final batch R)
        co_return;
    }

    // XI: Forever Offline (Squad healer range): squad mates' spell rules reach party members as far as the spell does
    const bool squadMate = m_Host->SquadRules();

    // XI: Forever Offline: the area reach of party effects (map.TRUST_AOE_RANGE) and the clock the rest of a rule counts in
    const bool    areaRetail = TrustAoeRetail();
    const int64_t nowMs      = std::chrono::duration_cast<std::chrono::milliseconds>(tick.time_since_epoch()).count();
    // (2026-11-23, final batch I-B) whether a rule before the current one acted on this pass: a Sneak/Trick Attack request made
    // after another rule's action is not completed between passes (that rule had priority on this pass)
    bool passActed = false;
    std::optional<timer::time_point> rangedReady;

    // XI: Forever Offline (alliances, 2026-12-13, squad_alliance.h): the member's alliance settings (all 0 outside an alliance
    // and its calls). (2026-12-14, the owner) Nothing acts before the rules: the sleep duty is the Stock sets' sleep rows, gated
    // on the built-in tactic sleepadds.
    namespace al         = squad::alliance;
    const AllyState ally = ReadAlly();

    const bool restRules = wakeOnly && POwner->GetLocalVar("SQUAD_REST_RULES") != 0;
    const bool hpRules   = HpRulesAreSupport(POwner); // (2026-12-17) its HP cures are support rules

    // (2026-12-21, Discord Jaymz "/ra gambit steps on ws gambit") a paired Sneak / Trick Attack waits for its weapon skill: only the
    // weapon skill rows and the support rules may act (sata::OtherRulesWait). Read again for every rule: the rules go on after one
    // acted, and the ability used by a rule above on this same pass (its effect not on yet: it lands with the ability's state)
    // let a ranged attack row start with it (Armbrust, 2.6 s: "they fired at essentially the same time").
    const bool sataEffectOn = POwner->StatusEffectContainer->HasStatusEffect({ xi::StatusEffect::SneakAttack, xi::StatusEffect::TrickAttack });

    // Didn't WS/MS, go for other Gambits
    for (auto& gambit : gambits)
    {
        if (tick < gambit.last_used + std::chrono::seconds(gambit.retry_delay))
        {
            continue;
        }

        // (alliances) the tactics gate: a rule out of play is skipped before its conditions are read; then the built-in
        // gates by what the row is (hold melee, hold magic, hold two-hours, kiting). Healing, support and hate rows go on.
        if (!al::InPlay(gambit.tactics_in, gambit.tactics_not, ally.tactics))
        {
            gambit.Note(note::Reason::Gated, tick);
            continue;
        }

        if (al::Held(gambit.category, gambit.target_selector == G_TARGET::ENEMY_ADD ? ally.addGates : ally.gates, gambit.free_two_hour, gambit.damage_two_hour))
        {
            gambit.Note(note::Reason::Held, tick);
            continue;
        }

        // (2026-12-26) "Weaken enemy" goes on under a hold, without its damage over time (SquadPickSpell)
        m_pickNoDamage       = al::Held(al::Category::Magic, gambit.target_selector == G_TARGET::ENEMY_ADD ? ally.addGates : ally.gates, false);
        m_pickLeavesAreaBuff = squadMate && supportOnly && !wakeOnly;
        m_pickTick           = tick;

        // (design 7.1, swap) an off tank's hate rows on the monster being fought wait while a tank before it stands; its
        // rules for an add keep going. So do a kiter's: it holds its monster with them. (soak 2026-12-14) A member that is
        // not one of the tanks leaves the main tank's monster to it as well (HateLeftToTank).
        // (review E6) asked only with alliances switched on: off, no member has a place among the tanks, and the walk over the
        // party for nothing is spared
        // (2026-12-17, the owner) not with plans: there a rule waits only for its own conditions, and the Stock rows say it themselves
        // (MAIN_TANK_NOT_ON)
        if (al::SwitchedOn() && !UsesPlans(POwner) && gambit.category == al::Category::Hate && gambit.target_selector != G_TARGET::ENEMY_ADD &&
            (ally.gates & al::Gate::Kiting) == 0 && HateLeftToTank(ally))
        {
            gambit.Note(note::Reason::OthersTurn, tick);
            continue;
        }

        // (B3b) out of combat: the support rules only, in their written order. (F18) resting in a fight: the "Wake to act"
        // rules only, whatever kind they are
        // (2026-12-13) a Raise rule too: a resting mate gets up for a fallen member (it stays seated when the spell cannot start)
        // (2026-12-17) with a plan's rest rows its cures, status cures and buffs too (SQUAD_REST_RULES: bots.lua xi.bots.restRules)
        const bool seated = wakeOnly && !IsWakeGambit(gambit) && !IsFallenGambit(gambit) && !(restRules && IsSupportGambit(gambit, hpRules));
        if (seated || (supportOnly && !wakeOnly && !IsSupportGambit(gambit, hpRules)))
        {
            gambit.Note(wakeOnly ? note::Reason::Resting : note::Reason::OnlyFight, tick);
            continue;
        }

        // XI: Forever Offline (2026-12-03, Discord Y'shtola; the owner: try it) an "Out of combat" rule (Protectra / Shellra after a
        // zone) waits until the player has stood still a few seconds (MasterMoving, set by the controller): no buffs cast after
        // a walking party, out of range by the time they land. A status cure (Sleep -> Cure) is not held back.
        // (2026-12-14, soak S) not a sleep on an add: a sleeper standing back keeps sleeping the adds that follow a walking player
        // (2026-12-15: off, as before)
        if (supportOnly && !wakeOnly && MasterMoving && IsOutOfCombatGambit(gambit) &&
            (gambit.target_selector != G_TARGET::ENEMY_ADD || !squad::alliance::SwitchedOn()))
        {
            gambit.Note(note::Reason::Moving, tick);
            continue;
        }

        // XI: Forever Offline (2026-12-05, Discord Art-Machine: "check position, adjust, then the next gambit") on its way to its
        // spot in a fight a squad mate only cures and fixes (the support rules); nukes, enfeebles and abilities wait until it is there
        if (OutOfPlace && squadMate && !supportOnly && !wakeOnly && !IsSupportGambit(gambit, hpRules))
        {
            gambit.Note(note::Reason::OutOfPlace, tick);
            continue;
        }

        // (2026-12-21) Sneak / Trick Attack waits for its weapon skill: nothing else comes in between (a ranged attack row did)
        if (!supportOnly &&
            sata::OtherRulesWait(m_sataFollowUp || m_sataAwaitWs, m_sataFollowUp || sataEffectOn, IsSupportGambit(gambit, hpRules),
                                 // (a weapon skill row only once the effect is on: before that the follow-up above starts it)
                                 sataEffectOn && !gambit.actions.empty() && gambit.actions.front().reaction == G_REACTION::WS))
        {
            gambit.Note(note::Reason::Turn, tick);
            continue;
        }

        // (other trusts only need the reach under the retail area range; squad mates always had it)
        const auto ruleSpell = (squadMate || areaRetail) ? RuleSpellReach(POwner, Spells(), gambit, areaRetail) : std::nullopt;

        // XI: Forever Offline: a rule that spreads an area effect from its caster (Protectra, a song, a roll) and keeps acting on
        // a member the area does not reach rests for that member (gambits_backoff.h). Only under the retail area range:
        // the stock server's trusts are always covered, so such a rule always converges there.
        const bool areaRule = areaRetail && ruleSpell.has_value() && ruleSpell->selfOnly && ruleSpell->radius > 0.0f;

        // (2026-12-19) the rule is one ability for one member: how far it reaches (0: it is not)
        const float memberAbilityReach = [&]
        {
            if (!squadMate || gambit.actions.empty() || gambit.actions.front().reaction != G_REACTION::JA || gambit.actions.front().select != G_SELECT::SPECIFIC)
            {
                return 0.0f;
            }

            const auto* PRuleAbility = ability::GetAbility(static_cast<xi::JobAbility>(gambit.actions.front().select_arg));
            const bool  forMember    = PRuleAbility != nullptr && !PRuleAbility->isPetAbility() &&
                                   (PRuleAbility->getValidTarget() & xi::TargetType::Enemy) == xi::TargetType::None &&
                                   (PRuleAbility->getValidTarget() & (xi::TargetType::PlayerParty | xi::TargetType::PlayerAlliance | xi::TargetType::Player)) != xi::TargetType::None;
            return forMember ? PRuleAbility->getRange() : 0.0f;
        }();

        auto isValidMember = [this, squadMate, areaRule, nowMs, memberAbilityReach, &ruleSpell, &gambit](CBattleEntity* PSettableTarget, CBattleEntity* PPartyTarget)
        {
            if (PSettableTarget || !PPartyTarget->isAlive() || POwner->loc.zone != PPartyTarget->loc.zone)
            {
                return false;
            }

            if (areaRule && m_AreaGuard.Blocked(gambit.identifier, PPartyTarget->id, nowMs))
            {
                return false;
            }

            if (!squadMate)
            {
                if (ruleSpell.has_value())
                {
                    return reach::WithinReach(POwner->loc.p, PPartyTarget->loc.p, reach::TrustPartyReach(ruleSpell)); // (an area effect on oneself: its radius)
                }

                return distance(POwner->loc.p, PPartyTarget->loc.p) <= 15.0f; // (other trusts: unchanged)
            }

            // XI: Forever Offline (2026-12-06) a caster that walks in first (a bot: AreaStepInReach) also counts the members it can
            // walk to, so a member out of the spell's radius still gets it
            const float stepIn = [&]
            {
                if (ruleSpell.has_value() && ruleSpell->selfOnly && ruleSpell->radius > 0.0f)
                {
                    return m_Host->AreaStepInReach();
                }

                return 0.0f;
            }();
            // (2026-12-17) and one that holds a chosen Range walks in for a cast on one member (CastWalkReach); (2026-12-19) every
            // character the engine runs, and for an ability used on one member too (Cover, Devotion ...: its own reach and the walk)
            const float hitboxes  = POwner->modelHitboxSize + PPartyTarget->modelHitboxSize;
            float       partyWalk = reach::PartyReach(true, ruleSpell, POwner->modelHitboxSize, PPartyTarget->modelHitboxSize);
            if (ruleSpell.has_value() ? !ruleSpell->selfOnly : memberAbilityReach > 0.0f)
            {
                if (const float walk = m_Host->CastWalkReach(true, PPartyTarget); walk > 0.0f)
                {
                    partyWalk = ruleSpell.has_value() ? partyWalk + walk : std::max(partyWalk, memberAbilityReach + hitboxes + walk);
                }
            }

            return reach::WithinReach(POwner->loc.p, PPartyTarget->loc.p, std::max(stepIn, partyWalk));
        };

        G_TARGET targetType = gambit.target_selector;

        CBattleEntity* target   = nullptr;
        CBattleEntity* PMatched = nullptr; // (whom the conditions hold for: not the target of the two TRIGGER_ selectors)

        // Capture all potential targets
        std::vector<CBattleEntity*> potentialTargets;

        // XI: Forever Offline (alliances, 2026-12-13): the members a party target may mean - the owner's own party (not its
        // player's: the player may sit in another party of the alliance), or wider when the rule has a scope and its
        // action's data allows it (ScopeMembers)
        const auto forMembers = [&](const std::function<void(CBattleEntity*)>& each)
        {
            for (auto* PMember : ScopeMembers(gambit, ally))
            {
                each(PMember);
            }
        };

        // (alliances: sleep safety) why a damage rule found nobody: its enemy sleeps and is not the kill target
        bool heldForSleeper = false;
        // (alliances, 2026-12-14) the kill order chose this rule's "Its enemy": its status says so (also once the member fights
        // the kill target itself, which the kill order makes it do within seconds: the note was otherwise gone by then)
        bool byKillOrder  = false;
        bool byKeepAsleep = false; // ... or "keep asleep <t>" chose the add

        if (targetType == G_TARGET::SELF || targetType == G_TARGET::TRIGGER_SELF_ACTION_TARGET)
        {
            potentialTargets.push_back(POwner);
        }
        else if (targetType == G_TARGET::TARGET || targetType == G_TARGET::TRIGGER_TARGET_ACTION_SELF)
        {
            auto* mob = POwner->GetBattleTarget();
            // XI: Forever Offline (2026-12-03): resting in a fight (the wake pass) the mate has no target of its own: the fight's
            if (mob == nullptr && wakeOnly && WakeTarget != nullptr && WakeTarget->isAlive())
            {
                mob = WakeTarget;
            }

            // XI: Forever Offline (alliances, 2026-12-13): with a kill order, the spells, shots and pacts that deal damage go
            // on its first monster (a weapon skill stays on the monster the member fights); and no damage rule goes on a
            // guarded sleeping monster that is not the kill target (squad_alliance.h)
            if (targetType == G_TARGET::TARGET && al::IsDamage(gambit.category))
            {
                // (only within casting distance: a member far from the kill target keeps to the monster it fights until it
                // has walked over)
                auto* PKill = KillTarget(ally);
                if (PKill != nullptr && gambit.category == al::Category::Magic &&
                    distance(POwner->loc.p, PKill->loc.p) <= reach::SquadSpellRange(20.0f) + POwner->modelHitboxSize + PKill->modelHitboxSize)
                {
                    byKillOrder = true;
                    mob         = PKill;
                }

                if (mob != nullptr && !al::DamageTargetOk(GuardedAsleep(mob, ally), PKill == nullptr || mob == PKill))
                {
                    mob            = nullptr;
                    heldForSleeper = true;
                }
            }

            potentialTargets.push_back(mob);
        }
        else if (targetType == G_TARGET::PARTY)
        {
            // clang-format off
                forMembers([&](CBattleEntity* PMember)
                {
                    if (isValidMember(target, PMember))
                    {
                        potentialTargets.push_back(PMember);
                    }
                });
            // clang-format on
        }
        else if (targetType == G_TARGET::PARTY_LOWEST_HPP)
        {
            // XI: Forever Offline: the same members as PARTY (alive, same zone, within 15 yalms), tried from the lowest HP%
            // up; equal HP% keeps party order. The first one whose conditions all match is the target.
            // clang-format off
                forMembers([&](CBattleEntity* PMember)
                {
                    if (isValidMember(target, PMember))
                    {
                        potentialTargets.push_back(PMember);
                    }
                });
            // clang-format on
            std::stable_sort(potentialTargets.begin(), potentialTargets.end(),
                             [&](const CBattleEntity* a, const CBattleEntity* b)
                             {
                                 // (2026-12-17) "support pt2": the members of that party first, then its own, each by HP%
                                 if (ServedFirst(gambit, ally, a) != ServedFirst(gambit, ally, b))
                                 {
                                     return ServedFirst(gambit, ally, a);
                                 }

                                 return a->GetHPP() < b->GetHPP();
                             });
        }
        else if (targetType == G_TARGET::MASTER)
        {
            potentialTargets.push_back(Master());
        }
        else if (targetType == G_TARGET::PARTY_DEAD)
        {
            auto* mob = POwner->GetBattleTarget();
            if (mob != nullptr)
            {
                // clang-format off
                    Master()->ForParty([&](CBattleEntity* PMember) {
                        if (PMember->isDead())
                        {
                            potentialTargets.push_back(PMember);
                        }
                    });
                // clang-format on
            }
        }
        else if (targetType == G_TARGET::PARTY_FALLEN)
        {
            potentialTargets = PickFallen(RuleRaiseSpell(Spells(), gambit), ScopeMembers(gambit, ally)); // (alliances: by the rule's scope)
        }
        else if (RoleBit(targetType) != 0 && (gambit.role_include != 0 || gambit.role_exclude != 0))
        {
            // XI: Forever Offline (Gambits 0.3.3, Bard role targeting): a member qualifies when it has ANY of the included
            // roles (the target's own role and role_include) and NONE of the excluded ones; exclusion wins. Each member is
            // looked at once, so one that matches several included roles is never a target twice. The roles are exactly
            // the single-role targets' below (a party role set with !squad partyrole decides; else the main job).
            auto inRole = [this](CBattleEntity* PMember, uint8 bit) -> bool
            {
                return InRole(PMember, bit);
            };
            auto anyRole = [&inRole](CBattleEntity* PMember, uint8 bits) -> bool
            {
                for (uint8 bit = 1; bit <= 16; bit = static_cast<uint8>(bit << 1)) // (2026-12-06: 16 = Healer)
                {
                    if ((bits & bit) != 0 && inRole(PMember, bit))
                    {
                        return true;
                    }
                }

                return false;
            };

            const auto include = static_cast<uint8>(RoleBit(targetType) | gambit.role_include);
            // clang-format off
                forMembers([&](CBattleEntity* PMember)
                {
                    if (isValidMember(target, PMember) && anyRole(PMember, include) && !anyRole(PMember, gambit.role_exclude))
                    {
                        potentialTargets.push_back(PMember);
                    }
                });
            // clang-format on
        }
        else if (targetType == G_TARGET::TANK)
        {
            // clang-format off
                forMembers([&](CBattleEntity* PMember)
                {
                    // XI: Forever Offline (job expansion): a role the squad set for a member (!squad partyrole) decides; without
                    // one, the main job (2026-12-01: one role per job, several roles possible: InRole, squad_party_role.h)
                    if (isValidMember(target, PMember) && InRole(PMember, squad::partyrole::Tank))
                    {
                        potentialTargets.push_back(PMember);
                    }
                });
            // clang-format on
        }
        else if (targetType == G_TARGET::MELEE)
        {
            // clang-format off
                forMembers([&](CBattleEntity* PMember)
                {
                    if (isValidMember(target, PMember) && InRole(PMember, squad::partyrole::Melee))
                    {
                        potentialTargets.push_back(PMember);
                    }
                });
            // clang-format on
        }
        else if (targetType == G_TARGET::RANGED)
        {
            // clang-format off
                forMembers([&](CBattleEntity* PMember)
                {
                    if (isValidMember(target, PMember) && InRole(PMember, squad::partyrole::Ranged))
                    {
                        potentialTargets.push_back(PMember);
                    }
                });
            // clang-format on
        }
        else if (targetType == G_TARGET::CASTER)
        {
            // clang-format off
                forMembers([&](CBattleEntity* PMember)
                {
                    if (isValidMember(target, PMember) && InRole(PMember, squad::partyrole::Mage))
                    {
                        potentialTargets.push_back(PMember);
                    }
                });
            // clang-format on
        }
        else if (targetType == G_TARGET::HEALER)
        {
            // XI: Forever Offline (2026-12-03, Discord Zariyah): the party's healers (role Healer, else White Mage)
            // clang-format off
                forMembers([&](CBattleEntity* PMember)
                {
                    if (isValidMember(target, PMember) && InRole(PMember, squad::partyrole::Healer))
                    {
                        potentialTargets.push_back(PMember);
                    }
                });
            // clang-format on
        }
        else if (targetType == G_TARGET::MAIN_TANK || targetType == G_TARGET::OFF_TANK)
        {
            // XI: Forever Offline (alliances, 2026-12-13): from the tanks role (ALLY_TANK on the members: the lowest place
            // alive is the main tank, the others are off tanks in their order). With no tanks role: Main tank = the members
            // with the party role Tank, Off tank = nobody.
            // (2026-12-17) on the monster the player holds himself with the role Tank, he is the Main tank, and they are all off tanks
            const uint32 mainPlace  = MainTankPlace();
            const uint32 activeTank = ActiveTank(POwner->GetBattleTarget());
            forMembers([&](CBattleEntity* PMember)
                       {
                           if (!isValidMember(target, PMember))
                           {
                               return;
                           }

                           const uint32 place  = PMember->GetLocalVar(al::VarTank);
                           const bool   wanted = [&]
                           {
                               if (targetType == G_TARGET::OFF_TANK)
                               {
                                   return al::IsOffTank(activeTank, PMember->id, mainPlace, place);
                               }

                               return IsMainTank(PMember, mainPlace, activeTank);
                           }();
                           if (wanted)
                           {
                               potentialTargets.push_back(PMember);
                           }
                       });
            std::ranges::stable_sort(potentialTargets, [](const CBattleEntity* a, const CBattleEntity* b)
                                     {
                                         return a->GetLocalVar(squad::alliance::VarTank) < b->GetLocalVar(squad::alliance::VarTank);
                                     });
        }
        else if (targetType == G_TARGET::TOP_ENMITY)
        {
            if (auto* PMob = dynamic_cast<CMobEntity*>(POwner->GetBattleTarget()))
            {
                // clang-format off
                    forMembers([&](CBattleEntity* PMember)
                    {
                        if (isValidMember(target, PMember) &&
                            PMob->PEnmityContainer->GetHighestEnmity() == PMember)
                        {
                            potentialTargets.push_back(PMember);
                        }
                    });
                // clang-format on
            }
        }
        else if (targetType == G_TARGET::ENEMY_ADD)
        {
            // XI: Forever Offline (F21): the awake adds within the rule's spell reach, nearest first (squad_add_target.h)
            float reachYalms   = ruleSpell.has_value() ? ruleSpell->range + POwner->modelHitboxSize + 1.0f : 20.0f;
            bool  abilityRule  = false; // (2026-11-29) a job ability rule: another mate's hold on an add does not stop it
            bool  sleepingOkay = false; // ... and Provoke / Animated Flourish (enmity only, they do not wake it) may go on a slept add
            // (2026-11-29) a rule of a job ability (Provoke, Shield Bash ...) looks as far as that ability reaches, not 20 yalms:
            // an add out of its reach was picked, the ability refused, and the rule tried again without effect
            if (!ruleSpell.has_value() && !gambit.actions.empty() && gambit.actions.front().reaction == G_REACTION::JA &&
                gambit.actions.front().select == G_SELECT::SPECIFIC)
            {
                if (const auto* PRuleAbility = ability::GetAbility(static_cast<xi::JobAbility>(gambit.actions.front().select_arg));
                    PRuleAbility != nullptr)
                {
                    abilityRule  = true;
                    sleepingOkay = PRuleAbility->getID() == xi::JobAbility::Provoke || PRuleAbility->getID() == xi::JobAbility::AnimatedFlourish;
                    if (PRuleAbility->getRange() > 0.0f)
                    {
                        reachYalms = PRuleAbility->getRange() + POwner->modelHitboxSize + 1.0f;
                    }
                }
            }
            // (2026-12-19, Discord tealeah: a Bard did not walk the few yalms to an add) and as far as this mate steps in for it: one that
            // fights up close only to put it to sleep
            if ((ruleSpell.has_value() && !ruleSpell->selfOnly) || abilityRule)
            {
                reachYalms += m_Host->CastWalkReach(!gambit.actions.empty() && PutsToSleep(RuleSpellSample(gambit.actions.front())));
            }

            // (alliances, 2026-12-14) "keep asleep <t>": a sleep rule's only add is that monster (KeepAsleepAdd)
            if (al::KeepAsleepId(ally.sleep) != 0 && RuleTurn(gambit) == al::Turn::Sleep)
            {
                potentialTargets = KeepAsleepAdd(reachYalms, ally);
                byKeepAsleep     = true;
            }
            else
            {
                // Enemy spells have no party reach. Use the bot's actual cast and step range once.
                // (2026-12-26: every enemy spell, not only the sleeps: Bind, Silence or a nuke stopped at 20 yalms)
                // Only a sleep on its own may treat the camp pull as a link.
                CSpell* PSleep = nullptr;
                if (gambit.actions.size() == 1)
                {
                    PSleep = RuleSpellSample(gambit.actions.front());
                }

                const bool sleepOnly = PutsToSleep(PSleep);
                if (POwner->objtype == TYPE_PC && battleutils::PlaysBySquadRules(POwner) && !gambit.actions.empty() &&
                    gambit.actions.front().reaction == G_REACTION::MA &&
                    (gambit.actions.front().select != G_SELECT::SQUAD_PICK || PicksForEnemy(gambit.actions.front())))
                {
                    // (a spell picked against the monster is not known yet: attack magic reaches 20 yalms in its data)
                    const CSpell* PRule = RuleSpellSample(gambit.actions.front());
                    if (PRule == nullptr || PRule->canTargetEnemy())
                    {
                        const float range = PRule != nullptr && PRule->getRange() > 0.0f ? PRule->getRange() : reach::SquadCastFloor;
                        reachYalms        = reach::SquadAddSpellReach(range, POwner->modelHitboxSize, m_Host->CastWalkReach(sleepOnly));
                    }
                }

                potentialTargets = PickAdds(reachYalms, sleepingOkay, abilityRule, sleepOnly);
            }

            // (2026-12-17, the owner) a sleep row leaves only a monster its kind of sleep never lands on (SleepNeverLands); after a resist
            // it tries again. Not the monster a "keep asleep <t>" names. The player is told once: bots.lua reads GAMBIT_NOSLEEP
            // (the monster's targid x 2, and 1 for light). Alliances switched off: the release's way
            if (al::SwitchedOn() && !byKeepAsleep && RuleTurn(gambit) == al::Turn::Sleep && !gambit.actions.empty())
            {
                if (auto* PSleep = RuleSpellSample(gambit.actions.front()); PSleep != nullptr)
                {
                    const auto kind = SleepKindOf(PSleep);
                    std::erase_if(potentialTargets, [kind, this](CBattleEntity* PFoe)
                                  {
                                      if (PFoe == nullptr || !SleepNeverLands(PFoe, kind))
                                      {
                                          return false;
                                      }

                                      POwner->SetLocalVar("GAMBIT_NOSLEEP", PFoe->targid * 2U + (kind == al::SleepKind::Dark ? 0U : 1U));
                                      return true;
                                  });
                }
            }
        }
        else if (targetType == G_TARGET::CURILLA)
        {
            // clang-format off
                forMembers([&](CBattleEntity* PMember)
                {
                    if (isValidMember(target, PMember))
                    {
                        const auto& name = PMember->getName();
                        if (strcmpi(name.c_str(), "curilla") == 0)
                        {
                            potentialTargets.push_back(PMember);
                        }
                    }
                });
            // clang-format on
        }

        if (potentialTargets.size() > 1 && DoomedFirst(gambit))
        {
            std::ranges::stable_partition(potentialTargets, [](const CBattleEntity* PMember)
                                          { return PMember != nullptr && PMember->StatusEffectContainer->HasStatusEffect(xi::StatusEffect::Doom); });
        }

        // For each potential target, check if the predicates resolves
        note::ClosestMiss miss; // (XI: Forever Offline: which condition to name when none does, gambits_rule_note.h)
        for (auto& potentialTarget : potentialTargets)
        {
            // All predicate groups must resolve successfully for the target to be considered
            bool   targetMatchAllPredicates = true;
            size_t groupsMet                = 0;
            size_t firstFailed              = note::ClosestMiss::None;
            for (size_t predicateGroupIndex = 0; predicateGroupIndex < gambit.predicate_groups.size(); ++predicateGroupIndex)
            {
                auto& predicateGroup = gambit.predicate_groups[predicateGroupIndex];
                if (!CheckTrigger(potentialTarget, gambit, predicateGroupIndex, predicateGroup))
                {
                    firstFailed              = targetMatchAllPredicates ? predicateGroupIndex : firstFailed;
                    targetMatchAllPredicates = false;
                }
                else
                {
                    ++groupsMet;
                }
            }

            miss.Take(groupsMet, firstFailed);

            // XI: Forever Offline (2026-12-10, the owner: "Remove ailment" only ever cleansed the player) a rule whose spell is
            // picked for its target (Cure to fit, Remove ailment, Erase: G_SELECT::SQUAD_PICK) and has nothing to cast on this
            // member - no ticked ailment, nothing missing - tries the next member instead of ending on the first one
            // ("Party: Always"). Not for the two selectors whose action goes to someone other than the one checked.
            if (targetMatchAllPredicates && gambit.target_selector != G_TARGET::TRIGGER_SELF_ACTION_TARGET &&
                gambit.target_selector != G_TARGET::TRIGGER_TARGET_ACTION_SELF)
            {
                for (const auto& action : gambit.actions)
                {
                    if (action.reaction == G_REACTION::MA)
                    {
                        CSpell* PFirst = RuleSpellSample(action);
                        if (action.select == G_SELECT::SQUAD_PICK)
                        {
                            const auto picked = SquadPickSpell(potentialTarget, action.select_arg);
                            targetMatchAllPredicates = picked.has_value();
                            PFirst                   = nullptr;
                            if (picked.has_value())
                            {
                                PFirst = spell::GetSpell(*picked);
                            }
                        }

                        // (fix 5, review 3-A #2) in a formed alliance a member a Cure (or the same -na) is already coming for is
                        // passed over and the row goes on to the next one; before, the row ended there for this pass
                        if (targetMatchAllPredicates && ally.party != 0 && HealComing(PFirst, potentialTarget))
                        {
                            targetMatchAllPredicates = false;
                        }

                        // (2026-12-26) and in a party: a member another mate is already casting this on (a Cure, a -na, Haste ...)
                        // is passed over. The cast would be refused (gambits_cast_policy.cpp), and the rule ended there
                        if (action.select == G_SELECT::HIGHEST && targetMatchAllPredicates && Spells() != nullptr)
                        {
                            if (const auto best = Spells()->GetBestAvailable(static_cast<xi::SpellFamily>(action.select_arg)); best.has_value())
                            {
                                PFirst = spell::GetSpell(*best);
                            }
                        }

                        if (targetMatchAllPredicates && PFirst != nullptr && potentialTarget->objtype != TYPE_MOB && !IsRealAreaSpell(PFirst) &&
                            (PFirst->getValidTarget() & xi::TargetType::PlayerParty) != xi::TargetType::None &&
                            castpolicy::CoveredByAnother(Master(), potentialTarget, PFirst))
                        {
                            targetMatchAllPredicates = false;
                        }

                        break; // (only the rule's first spell is cast)
                    }
                }
            }

            if (targetMatchAllPredicates)
            {
                PMatched = potentialTarget;
                if (gambit.target_selector == G_TARGET::TRIGGER_SELF_ACTION_TARGET)
                {
                    target = POwner->GetBattleTarget(); // switch back to target before action for correct target selection in actions
                    break;
                }
                else if (gambit.target_selector == G_TARGET::TRIGGER_TARGET_ACTION_SELF)
                {
                    target = POwner; // switch to self before action for correct target selection in actions
                    break;
                }
                target = potentialTarget;
                break;
            }
        }

        // No target matched, continue to next gambit
        if (!target)
        {
            if (heldForSleeper)
            {
                gambit.Note(note::Reason::Asleep, tick);
            }
            else
            {
                gambit.Note(note::WhenNoTarget(miss), tick, miss.group);
            }

            continue;
        }

        // XI: Forever Offline (alliances, 2026-12-13, design 6.5) an "in turn" rule: one member takes each event, by the
        // role's turn order; the others step back (MyTurn)
        if (gambit.in_turn && !MyTurn(gambit, target, tick))
        {
            gambit.Note(note::Reason::OthersTurn, tick);
            continue;
        }

        // (why the rule's spell may not go now: it would wake a sleeping monster)
        auto blockedBy = note::Reason::NotReady;

        // Pre resolve actions and perform simple recast/availability checks.
        // This prevents attempting to cast multiple spells in the same tick (which doesn't work)
        // and ensures all actions are available before starting.
        std::vector<bool>             canExecute(gambit.actions.size(), true);
        std::vector<Maybe<xi::Spell>> resolvedSpells(gambit.actions.size(), std::nullopt);

        // Helper to resolve a spell action to a valid xi::Spell if possible.
        auto ResolveMA = [&](const Action_t& action, CBattleEntity* resolvedTarget) -> Maybe<xi::Spell>
        {
            if (action.select == G_SELECT::SPECIFIC)
            {
                return Spells()->GetAvailable(static_cast<xi::Spell>(action.select_arg));
            }
            else if (action.select == G_SELECT::HIGHEST)
            {
                return Spells()->GetBestAvailable(static_cast<xi::SpellFamily>(action.select_arg));
            }
            else if (action.select == G_SELECT::LOWEST)
            {
                // Not implemented yet: treat as unavailable
                return std::nullopt;
            }
            else if (action.select == G_SELECT::BEST_INDI)
            {
                auto* PMaster = Master();
                return Spells()->GetBestIndiSpell(PMaster);
            }
            else if (action.select == G_SELECT::ENTRUSTED)
            {
                auto* PMaster = Master();
                // Entrusted spells target master
                return Spells()->GetBestEntrustedSpell(PMaster);
            }
            else if (action.select == G_SELECT::BEST_AGAINST_TARGET)
            {
                auto spell_to_cast = static_cast<xi::Spell>(action.select_arg);
                return Spells()->GetBestAgainstTargetWeakness(resolvedTarget, spell_to_cast);
            }
            else if (action.select == G_SELECT::DEF_BAR_ELEMENT)
            {
                auto maybeSpellId = Spells()->GetAvailable(xi::Spell::Barfire);
                auto element      = POwner->GetLocalVar("[Gambit]CastElement");

                if (element != 0)
                {
                    switch (static_cast<xi::Element>(element))
                    {
                        case xi::Element::Fire:
                            maybeSpellId = xi::Spell::Barfire;
                            break;
                        case xi::Element::Ice:
                            maybeSpellId = xi::Spell::Barblizzard;
                            break;
                        case xi::Element::Wind:
                            maybeSpellId = xi::Spell::Baraero;
                            break;
                        case xi::Element::Earth:
                            maybeSpellId = xi::Spell::Barstone;
                            break;
                        case xi::Element::Thunder:
                            maybeSpellId = xi::Spell::Barthunder;
                            break;
                        case xi::Element::Water:
                            maybeSpellId = xi::Spell::Barwater;
                            break;
                        default:
                            break;
                    }
                }
                return maybeSpellId;
            }
            else if (action.select == G_SELECT::STORM_DAY)
            {
                return Spells()->GetStormDay();
            }
            else if (action.select == G_SELECT::HELIX_DAY)
            {
                return Spells()->GetHelixDay();
            }
            else if (action.select == G_SELECT::EN_MOB_WEAKNESS)
            {
                return EnspellForWeakness(POwner, Spells()); // (R17) none without an enemy or while that Enspell is on
            }
            else if (action.select == G_SELECT::STORM_MOB_WEAKNESS)
            {
                return Spells()->StormDayAgainstTargetWeakness(resolvedTarget);
            }
            else if (action.select == G_SELECT::HELIX_MOB_WEAKNESS)
            {
                return Spells()->HelixAgainstTargetWeakness(resolvedTarget);
            }
            else if (action.select == G_SELECT::RANDOM)
            {
                return Spells()->GetSpell();
            }
            else if (action.select == G_SELECT::MB_ELEMENT)
            {
                // XI: Forever Offline (job expansion): the burst element, tier and timing are chosen from the real
                // skillchain effect: see BestBurstSpell. Nothing is cast when no spell can land inside the window.
                return BestBurstSpell(resolvedTarget, action.select_arg); // (F10) select_arg = the tier cap, 0 none
            }
            else if (action.select == G_SELECT::BEST_AOE_WEAKNESS)
            {
                return BestAoeAgainstWeakness(resolvedTarget); // (2026-11-29) the -ga of the target's weakness
            }
            else if (action.select == G_SELECT::SQUAD_PICK)
            {
                return SquadPickSpell(resolvedTarget, action.select_arg); // (2026-12-09) Cure to fit, Remove ailment
            }

            return std::nullopt;
        };

        // First pass: validate availability and prevent executing multiple spells in the same tick.
        int firstMAIndex = -1;
        for (size_t i = 0; i < gambit.actions.size(); ++i)
        {
            const auto& action = gambit.actions[i];
            if (action.reaction == G_REACTION::MA)
            {
                if (firstMAIndex == -1)
                {
                    firstMAIndex    = static_cast<int>(i);
                    auto maybeSpell = ResolveMA(action, target);
                    // XI: Forever Offline (2026-12-03, Discord Y'shtola; the owner: try it) out of combat, Protectra / Shellra are
                    // left to the squad mate with the highest tier: a /WHM no longer casts its lower one first
                    // (2026-12-26: asked here; it stood in a branch that was never reached.) For 20 seconds at most, so nobody goes
                    // without when that mate does not get to it
                    // ("Keep buffs up" asks the same for each of its spells: SquadPickSpell)
                    if (maybeSpell.has_value() && action.select == G_SELECT::HIGHEST && squadMate && supportOnly && !wakeOnly && LeaveAreaBuff(maybeSpell.value(), tick))
                    {
                        maybeSpell = std::nullopt;
                    }

                    // XI: Forever Offline (2026-12-06, Discord reports / play test: a resting mage never woke to nuke) only the
                    // out-of-combat pass refuses a spell on an enemy; the wake pass (resting in a fight) is in a fight
                    // (alliances, 2026-12-14) an add rule's spell is not refused there: it goes on a monster that fights the party
                    // (gambits_support.h IsAddOutOfCombatRule)
                    const bool  outOfCombatPass = supportOnlyIn && !wakeOnly && (gambit.target_selector != G_TARGET::ENEMY_ADD || !squad::alliance::SwitchedOn());
                    const auto* PSupportSpell   = [&]() -> const CSpell*
                    {
                        if (outOfCombatPass && maybeSpell.has_value())
                        {
                            return spell::GetSpell(maybeSpell.value());
                        }

                        return nullptr;
                    }();
                    if (!maybeSpell.has_value() || (outOfCombatPass && (PSupportSpell == nullptr || PSupportSpell->canTargetEnemy())))
                    {
                        // Couldn't resolve first spell -> cannot use this gambit now
                        // (B3b: out of combat, never a spell cast on an enemy)
                        canExecute[i] = false;
                    }
                    else
                    {
                        resolvedSpells[i] = maybeSpell;
                        // (alliances) sleep safety, and a member of another party the spell cannot reach
                        if (const auto blocked = SpellBlocked(gambit, spell::GetSpell(maybeSpell.value()), target, ally); blocked.has_value())
                        {
                            canExecute[i] = false;
                            blockedBy     = blocked.value();
                        }
                    }
                }
                else
                {
                    // More than one spell present: skip additional spells to avoid casting two spells in a row.
                    canExecute[i] = false;
                }
            }
            else if (action.reaction == G_REACTION::JA)
            {
                // Basic validation: SPECIFIC must exist
                if (action.select == G_SELECT::SPECIFIC)
                {
                    if (ability::GetAbility(static_cast<xi::JobAbility>(action.select_arg)) == nullptr)
                    {
                        canExecute[i] = false;
                    }
                }

                // (2026-11-30, Discord Cove) out of combat ("Out of combat" rules, gambits_support.h IsOutOfCombatRule): never an
                // ability that can go on an enemy (Provoke, Steal ...): there is no fight to use it in
                if (supportOnlyIn && !wakeOnly)
                {
                    const auto* PSupportAbility = ability::GetAbility(static_cast<xi::JobAbility>(action.select_arg));
                    if (PSupportAbility == nullptr || (PSupportAbility->getValidTarget() & xi::TargetType::Enemy) != xi::TargetType::None)
                    {
                        canExecute[i] = false;
                    }
                }
                // Other JA selects rely on TP checks; allow for now.
            }
            else if (action.reaction == G_REACTION::PACT)
            {
                // (2026-11-30) a Blood Pact: only a squad Summoner asks for one, and out of combat never on a monster
                // (squad_pact_rule.h)
                namespace pr = squad::pactrule;
                if (!pr::MayAsk(squadMate, static_cast<int>(POwner->GetMJob())) ||
                    !pr::AllowedOutOfCombat(supportOnlyIn && !wakeOnly, target != nullptr && target->objtype == TYPE_MOB))
                {
                    canExecute[i] = false;
                }

                // (alliances: sleep safety) an area Blood Pact that would reach a guarded sleeping monster
                const auto* PPact = ability::GetAbility(static_cast<xi::JobAbility>(action.select_arg));
                if (canExecute[i] && PPact != nullptr && PPact->isAoE() && target != nullptr && target->objtype == TYPE_MOB)
                {
                    const CBattleEntity* PKill = KillTarget(ally);
                    if (PKill == nullptr)
                    {
                        PKill = POwner->GetBattleTarget();
                    }

                    if (SleeperInArea(target->loc.p, static_cast<float>(PPact->getRadius()), PKill, ally))
                    {
                        canExecute[i] = false;
                        blockedBy     = note::Reason::Asleep;
                    }
                }
            }
            else if (action.reaction == G_REACTION::ITEM)
            {
                // (2026-12-03, D14) "Use item": only a squad mate, and only on itself. (Squadmates V2, 2026-12-12) a character (a
                // squad mate's body, a bot) may use it on the rule's target too: an enemy (an Anima), a party member; the item's
                // own check decides (modules/custom/v2/items.lua, the game's item use). A Trust stays on itself.
                if (!squadMate || target == nullptr || (target != POwner && POwner->objtype != TYPE_PC))
                {
                    canExecute[i] = false;
                }
            }
            else if (action.reaction == G_REACTION::PET)
            {
                // (Gambits-only plan, phase 2c) a pet command: only a member the squad rules run for, and only on itself
                if (!squadMate || target != POwner)
                {
                    canExecute[i] = false;
                }
            }
            else if (action.reaction == G_REACTION::WS)
            {
                // (Gambits-only plan, phase 2b) a weapon skill row: in a fight only, with the TP and a weapon skill to use
                if (supportOnly || POwner->health.tp < 1000 || tp_skills.empty() || POwner->GetBattleTarget() == nullptr ||
                    controller->ScriptHolds(trust_hold::HoldWeaponSkill))
                {
                    canExecute[i] = false;
                }
            }
            else if (action.reaction == G_REACTION::MS)
            {
                if (action.select == G_SELECT::SPECIFIC)
                {
                    // No further pre-check available here; assume ok.
                }
            }
            else if (action.reaction == G_REACTION::RATTACK)
            {
                // Always available
            }
        }

        // If none of the actions are executable, skip this gambit
        bool anyExecutable = std::ranges::any_of(canExecute, [](bool v)
                                                 {
                                                     return v;
                                                 });
        if (!anyExecutable)
        {
            gambit.Note(blockedBy, tick); // (NotReady, or what the alliance settings held it for)
            continue;
        }

        // Execute actions that passed the pre-checks. Use resolvedSpells for spells where available.
        // XI: Forever Offline: an action counts as executed only when the controller started it (Cast/Ability/MobSkill
        // returned true; RangedAttack: its own delay passed). A refused action no longer starts the rule's retry timer.
        bool executedAnyAction = false;
        // XI: Forever Offline (2026-12-14, gear swaps for squads): this rule's gear set, for as long as its actions are run
        // (until the end of this pass over the rule, however it is left)
        const GearSetScope gearSetScope(static_cast<CBattleEntity*>(POwner), gambit.gear_set);
        // (2026-11-30) a rule of Blood Pacts only: the avatar acts, the mate's turn stays free (squad_pact_rule.h)
        bool pactOnly = std::ranges::all_of(gambit.actions, [](const Action_t& a)
                                            {
                                                return a.reaction == G_REACTION::PACT;
                                            });
        for (size_t i = 0; i < gambit.actions.size(); ++i)
        {
            if (!canExecute[i])
            {
                continue;
            }

            const auto& action = gambit.actions[i];

            if (action.reaction == G_REACTION::RATTACK)
            {
                // CRangeState enforces this free phase after the weapon returns.
                // Do not swap ammo or submit a shot the state will refuse as too early.
                if (const auto* PChar = dynamic_cast<CCharEntity*>(POwner))
                {
                    const auto delay = std::chrono::milliseconds(settings::get<uint32>("main.RANGED_ATTACK_FREE_PHASE_DELAY"));
                    const auto ready = PChar->m_LastRangedAttackTime + delay;
                    if (tick < ready)
                    {
                        rangedReady = ready;
                        TraceRefusal(POwner, "ra", 0, target->entityId(), "ranged recovery");
                        continue;
                    }
                }

                // (Squadmates V2, 2026-12-12) "Ranged attack with <ammunition>": a character puts that ammunition on first
                // (RequestRuleAmmo). A Trust wears none: it shoots as with a plain ranged attack.
                if (!RequestRuleAmmo(action.select_arg))
                {
                    continue;
                }

                executedAnyAction = controller->RangedAttack(target->entityId()) || executedAnyAction;
            }
            else if (action.reaction == G_REACTION::MA)
            {
                // XI: Forever Offline (2026-12-13) a Raise out of reach: the mate walks there first. The rules after this one wait, as
                // after a cast (the rules before it had their turn); no walk: they go on.
                if (gambit.target_selector == G_TARGET::PARTY_FALLEN)
                {
                    const CSpell* PRaise = resolvedSpells[i].has_value() ? spell::GetSpell(resolvedSpells[i].value()) : nullptr;
                    if (PRaise == nullptr)
                    {
                        continue;
                    }

                    if (distance(POwner->loc.p, target->loc.p) > RaiseReach(POwner, target, PRaise))
                    {
                        if (controller->WalkToFallen(target, resolvedSpells[i].value()))
                        {
                            gambit.Note(note::Reason::Walking, tick);
                            co_return;
                        }

                        continue;
                    }
                }

                // Use the pre resolved spell if present, otherwise fall back
                if (resolvedSpells[i].has_value())
                {
                    executedAnyAction = controller->Cast(target->entityId(), resolvedSpells[i].value()) || executedAnyAction;
                    if (controller->StartedStepIn())
                    {
                        m_steppedRule = gambit.identifier; // (its wait starts when the cast does: SteppedCastStarted)
                    }
                }
                else
                {
                    // Fallback to original, keeps existing behavior for selection
                    if (action.select == G_SELECT::SPECIFIC)
                    {
                        auto spell_id = Spells()->GetAvailable(static_cast<xi::Spell>(action.select_arg));
                        if (spell_id.has_value())
                        {
                            executedAnyAction = controller->Cast(target->entityId(), spell_id.value()) || executedAnyAction;
                        }
                    }
                    else if (action.select == G_SELECT::HIGHEST)
                    {
                        auto spell_id = Spells()->GetBestAvailable(static_cast<xi::SpellFamily>(action.select_arg));
                        if (spell_id.has_value())
                        {
                            executedAnyAction = controller->Cast(target->entityId(), spell_id.value()) || executedAnyAction;
                        }
                    }
                    else if (action.select == G_SELECT::BEST_INDI)
                    {
                        auto* PMaster  = Master();
                        auto  spell_id = Spells()->GetBestIndiSpell(PMaster);
                        if (spell_id.has_value())
                        {
                            executedAnyAction = controller->Cast(target->entityId(), spell_id.value()) || executedAnyAction;
                        }
                    }
                    else if (action.select == G_SELECT::ENTRUSTED)
                    {
                        auto* PMaster  = Master();
                        auto  spell_id = Spells()->GetBestEntrustedSpell(PMaster);
                        target         = PMaster;
                        if (spell_id.has_value())
                        {
                            executedAnyAction = controller->Cast(target->entityId(), spell_id.value()) || executedAnyAction;
                        }
                    }
                    else if (action.select == G_SELECT::BEST_AGAINST_TARGET)
                    {
                        auto spell_to_cast = static_cast<xi::Spell>(action.select_arg);
                        auto spell_id      = Spells()->GetBestAgainstTargetWeakness(target, spell_to_cast);
                        if (spell_id.has_value())
                        {
                            executedAnyAction = controller->Cast(target->entityId(), spell_id.value()) || executedAnyAction;
                        }
                    }
                    else if (action.select == G_SELECT::DEF_BAR_ELEMENT)
                    {
                        auto maybeSpellId = Spells()->GetAvailable(xi::Spell::Barfire);
                        auto element      = POwner->GetLocalVar("[Gambit]CastElement");

                        if (element != 0)
                        {
                            switch (static_cast<xi::Element>(element))
                            {
                                case xi::Element::Fire:
                                    maybeSpellId = xi::Spell::Barfire;
                                    break;
                                case xi::Element::Ice:
                                    maybeSpellId = xi::Spell::Barblizzard;
                                    break;
                                case xi::Element::Wind:
                                    maybeSpellId = xi::Spell::Baraero;
                                    break;
                                case xi::Element::Earth:
                                    maybeSpellId = xi::Spell::Barstone;
                                    break;
                                case xi::Element::Thunder:
                                    maybeSpellId = xi::Spell::Barthunder;
                                    break;
                                case xi::Element::Water:
                                    maybeSpellId = xi::Spell::Barwater;
                                    break;
                                default:
                                    break;
                            }

                            if (maybeSpellId.has_value())
                            {
                                executedAnyAction = controller->Cast(target->entityId(), maybeSpellId.value()) || executedAnyAction;
                            }
                        }
                    }
                    else if (action.select == G_SELECT::STORM_DAY)
                    {
                        auto spell_id = Spells()->GetStormDay();
                        if (spell_id.has_value())
                        {
                            executedAnyAction = controller->Cast(target->entityId(), spell_id.value()) || executedAnyAction;
                        }
                    }
                    else if (action.select == G_SELECT::HELIX_DAY)
                    {
                        auto spell_id = Spells()->GetHelixDay();
                        if (spell_id.has_value())
                        {
                            executedAnyAction = controller->Cast(target->entityId(), spell_id.value()) || executedAnyAction;
                        }
                    }
                    else if (action.select == G_SELECT::EN_MOB_WEAKNESS)
                    {
                        auto spell_id = EnspellForWeakness(POwner, Spells()); // (R17)
                        if (spell_id.has_value())
                        {
                            executedAnyAction = controller->Cast(POwner->entityId(), spell_id.value()) || executedAnyAction;
                        }
                    }
                    else if (action.select == G_SELECT::STORM_MOB_WEAKNESS)
                    {
                        auto spell_id = Spells()->StormDayAgainstTargetWeakness(target);
                        if (spell_id.has_value())
                        {
                            executedAnyAction = controller->Cast(POwner->entityId(), spell_id.value()) || executedAnyAction;
                        }
                    }
                    else if (action.select == G_SELECT::HELIX_MOB_WEAKNESS)
                    {
                        auto spell_id = Spells()->HelixAgainstTargetWeakness(target);
                        if (spell_id.has_value())
                        {
                            executedAnyAction = controller->Cast(target->entityId(), spell_id.value()) || executedAnyAction;
                        }
                    }
                    else if (action.select == G_SELECT::RANDOM)
                    {
                        auto spell_id = Spells()->GetSpell();
                        if (spell_id.has_value())
                        {
                            executedAnyAction = controller->Cast(target->entityId(), spell_id.value()) || executedAnyAction;
                        }
                    }
                    else if (action.select == G_SELECT::MB_ELEMENT)
                    {
                        // (not reached: ResolveMA already chose the burst; kept to the same choice for safety)
                        if (auto spell_id = BestBurstSpell(target, action.select_arg))
                        {
                            executedAnyAction = controller->Cast(target->entityId(), spell_id.value()) || executedAnyAction;
                        }
                    }
                    else if (action.select == G_SELECT::BEST_AOE_WEAKNESS)
                    {
                        if (auto spell_id = BestAoeAgainstWeakness(target))
                        {
                            executedAnyAction = controller->Cast(target->entityId(), spell_id.value()) || executedAnyAction;
                        }
                    }
                }
            }
            else if (action.reaction == G_REACTION::JA)
            {
                auto* PAbility = ability::GetAbility(static_cast<xi::JobAbility>(action.select_arg));
                if (PAbility == nullptr)
                {
                    // If SPECIFIC was validated earlier this shouldn't happen; skip this action.
                    continue;
                }

                auto mLevel = POwner->GetMLevel();

                if (action.select == G_SELECT::HIGHEST_WALTZ)
                {
                    auto currentTP = POwner->health.tp;

                    // clang-format off
                        xi::JobAbility wlist[5] =
                        {
                            xi::JobAbility::CuringWaltzV,
                            xi::JobAbility::CuringWaltzIv,
                            xi::JobAbility::CuringWaltzIii,
                            xi::JobAbility::CuringWaltzIi,
                            xi::JobAbility::CuringWaltz,
                        };
                    // clang-format on

                    for (const auto& waltzId : wlist)
                    {
                        auto* PWaltzAbility = ability::GetAbility(static_cast<xi::JobAbility>(waltzId));
                        if (PWaltzAbility == nullptr)
                        {
                            continue;
                        }

                        auto   waltzLevel = PWaltzAbility->getLevel();
                        uint16 tpCost     = 0;

                        if (mLevel >= waltzLevel)
                        {
                            switch (PWaltzAbility->getID())
                            {
                                case xi::JobAbility::CuringWaltzV:
                                    tpCost = 800;
                                    break;
                                case xi::JobAbility::CuringWaltzIv:
                                    tpCost = 650;
                                    break;
                                case xi::JobAbility::CuringWaltzIii:
                                    tpCost = 500;
                                    break;
                                case xi::JobAbility::CuringWaltzIi:
                                    tpCost = 350;
                                    break;
                                case xi::JobAbility::CuringWaltz:
                                    tpCost = 200;
                                    break;
                                default:
                                    break;
                            }

                            if (tpCost != 0 && currentTP >= tpCost)
                            {
                                PAbility = PWaltzAbility;
                                executedAnyAction = controller->Ability(target->entityId(), std::to_underlying(PAbility->getID())) || executedAnyAction;
                            }
                        }
                    }
                }

                // XI: Forever Offline: an ability that can only be used on allies (no enemy flag, e.g. Cover: party) goes to the
                // rule's own target (MASTER, PARTY, TANK ...); before, every non-self ability went to the enemy and such a rule
                // could never work. Self-only abilities go to the mate, enemy abilities (Provoke, Shield Bash) to the enemy, as before.
                const auto validTargets = PAbility->getValidTarget();
                if (validTargets == xi::TargetType::Self)
                {
                    target = POwner;
                }
                else if ((validTargets & xi::TargetType::Enemy) == xi::TargetType::None &&
                         (validTargets & (xi::TargetType::PlayerParty | xi::TargetType::PlayerAlliance | xi::TargetType::Player | xi::TargetType::Npc)) != xi::TargetType::None && target != nullptr &&
                         target->objtype != TYPE_MOB)
                {
                    // keep the rule's resolved target (the ability's own target check refuses a wrong one)
                }
                else if (targetType == G_TARGET::ENEMY_ADD && target != nullptr && target->objtype == TYPE_MOB)
                {
                    // XI: Forever Offline (2026-11-29, Discord "Add nearest awake > provoke"): an enemy ability on an "Add" rule goes
                    // to that add (Provoke, Shield Bash, Flourishes, Steal ...). Before, every enemy ability was sent to the mate's
                    // main target, so an add rule with an ability never reached the add; spells always kept it.
                }
                else
                {
                    target = POwner->GetBattleTarget();
                }

                if (action.select == G_SELECT::SPECIFIC)
                {
                    // XI: Forever Offline (job expansion): a squad thief whose Rule Set uses Sneak Attack / Trick Attack
                    // (squad.lua sets SQUAD_SATA_MANAGED). The rule decides WHEN; the squad moves the thief into place
                    // (squadThiefTick -> SQUAD_FLANK) and says when the position is right (SQUAD_SATA_READY = the ability).
                    // Until then the ability is only requested, not used (not executed: no retry timer).
                    const auto abilityId = std::to_underlying(PAbility->getID());
                    // (2026-11-23, gambits_sata.h) paired with the weapon skill (the rule needs TP): neither asked for nor
                    // used while that weapon skill could not go now - a closer waiting for a window, an opener waiting
                    // for a partner, a higher TP threshold, out of range. A request already made is withdrawn (no back-off),
                    // so the thief stops moving for it and the weapon skill hold ends as before.
                    // Below 1000 TP no weapon skill is possible at all, so a rule that asks for less TP (TP >= 500) keeps
                    // using its ability on its own there, as before.
                    const bool paired = (abilityId == std::to_underlying(xi::JobAbility::SneakAttack) || abilityId == std::to_underlying(xi::JobAbility::TrickAttack)) && POwner->health.tp >= 1000 &&
                                        POwner->GetLocalVar("SQUAD_SATA_WSHOLD") != 0 && POwner->GetLocalVar("SQUAD_SATA_MANAGED") != 0;
                    // (option B) a closer facing an opening it closes: asked for from the moment the opening lands, used only
                    // when it ends about as the window opens or later and the close still lands with the safety margin;
                    // otherwise the close goes without it. Without such an opening: due-now, as above.
                    bool allowed = false;
                    std::optional<timer::time_point> closerOpeningStart; // (final batch I-B) the opening this request is for
                    if (paired)
                    {
                        const auto opening = CloserOpening(POwner->GetBattleTarget());
                        if (opening.has_value())
                        {
                            const auto step = sata::CloserSaStep(opening->first, opening->second, timer::count_milliseconds(battleutils::GetAnimationLock(PAbility->getActionType(), std::to_underlying(PAbility->getAnimationID())).value_or(0ms)));
                            allowed = POwner->GetLocalVar("SQUAD_SATA_READY") == abilityId ? step == sata::CloseSa::Use : step != sata::CloseSa::TooLate;
                            closerOpeningStart = SataOpeningStart(POwner->GetBattleTarget());
                        }
                        else
                        {
                            allowed = WeaponSkillWouldFire();
                        }
                    }

                    if (paired && !sata::MayPrepare(true, allowed))
                    {
                        if (POwner->GetLocalVar("SQUAD_SATA_REQ") == abilityId)
                        {
                            POwner->SetLocalVar("SQUAD_SATA_REQ", 0);
                            POwner->SetLocalVar("SQUAD_SATA_TGT", 0);
                        }
                        m_sataReqAbility = 0; // (final batch: nothing left for I-B to complete)
                        continue;
                    }

                    if ((abilityId == std::to_underlying(xi::JobAbility::SneakAttack) || abilityId == std::to_underlying(xi::JobAbility::TrickAttack)) && POwner->GetLocalVar("SQUAD_SATA_MANAGED") != 0 &&
                        POwner->GetLocalVar("SQUAD_SATA_READY") != abilityId)
                    {
                        // (on recast: nothing to prepare - no request, so the thief does not move for it. Trust recasts are
                        //  kept by ability id, CBattleEntity::OnAbility.)
                        if (m_Host->HasAbilityRecast(abilityId))
                        {
                            continue;
                        }

                        if (POwner->GetLocalVar("SQUAD_SATA_REQ") != abilityId)
                        {
                            POwner->SetLocalVar("SQUAD_SATA_REQ", abilityId);
                            POwner->SetLocalVar("SQUAD_SATA_REQ_AT", nowSeconds());
                        }

                        // (2026-11-23, final batch I-B) this pass's rule authorizes the request for this closer opening; it may be
                        // completed on the tick the thief is in position (TryUseSataWhenReady) - only for this opening, and only
                        // when no earlier rule acted on this pass (that rule had priority). Any other request: rules passes only.
                        m_sataReqAbility = closerOpeningStart.has_value() ? abilityId : 0;
                        m_sataReqOpening = closerOpeningStart.value_or(timer::time_point{});
                        m_sataReqClean   = !passActed;
                        continue;
                    }

                    if (target != nullptr)
                    {
                        const bool used   = controller->Ability(target->entityId(), std::to_underlying(PAbility->getID()));
                        executedAnyAction = used || executedAnyAction;
                        if (used && paired)
                        {
                            // (gambits_sata.h) the weapon skill follows on the first tick the mate is free again
                            m_sataFollowUp      = true;
                            m_sataFollowUpUntil = tick + std::chrono::milliseconds(sata::FollowUpWindowMs);
                            m_sataUsedAbility   = abilityId; // (final batch I-C: its last tick; taken after the state was entered)
                            m_sataUsedAt        = timer::now();
                            m_sataReqAbility    = 0;
                            m_sataStackTried    = false;     // (2026-12-08: the other of the two may follow it)
                            PauseAttacksForSata(tick);
                        }
                    }
                }

                if (action.select == G_SELECT::BEST_SAMBA)
                {
                    auto   currentTP = POwner->health.tp;
                    uint16 tpCost    = 0;

                    if (mLevel >= 5)
                    {
                        if (mLevel > 65)
                        {
                            if (PartyHasHealer())
                            {
                                if (auto* PSambaAbility = ability::GetAbility(xi::JobAbility::HasteSamba))
                                {
                                    PAbility = PSambaAbility;
                                    tpCost   = 350;
                                }
                            }
                            else
                            {
                                if (auto* PSambaAbility = ability::GetAbility(xi::JobAbility::DrainSambaIii))
                                {
                                    PAbility = PSambaAbility;
                                    tpCost   = 400;
                                }
                            }
                        }
                        else if (mLevel < 65 && mLevel > 45)
                        {
                            if (PartyHasHealer())
                            {
                                if (auto* PSambaAbility = ability::GetAbility(xi::JobAbility::HasteSamba))
                                {
                                    PAbility = PSambaAbility;
                                    tpCost   = 350;
                                }
                            }
                            else
                            {
                                if (auto* PSambaAbility = ability::GetAbility(xi::JobAbility::DrainSambaIi))
                                {
                                    PAbility = PSambaAbility;
                                    tpCost   = 250;
                                }
                            }
                        }
                        else if (mLevel < 45 && mLevel > 35)
                        {
                            if (auto* PSambaAbility = ability::GetAbility(xi::JobAbility::DrainSambaIi))
                            {
                                PAbility = PSambaAbility;
                                tpCost   = 250;
                            }
                        }
                        else
                        {
                            if (auto* PSambaAbility = ability::GetAbility(xi::JobAbility::DrainSamba))
                            {
                                PAbility = PSambaAbility;
                                tpCost   = 100;
                            }
                        }
                    }

                    if (tpCost != 0 && (currentTP >= tpCost))
                    {
                        executedAnyAction = controller->Ability(target->entityId(), std::to_underlying(PAbility->getID())) || executedAnyAction;
                    }
                }
                else if (action.select == G_SELECT::RUNE_DAY)
                {
                    uint32 localVarElement = POwner->GetLocalVar("[Gambit]CastElement");
                    uint32 element         = std::to_underlying(battleutils::GetDayElement());
                    auto   ability         = xi::JobAbility::Ignis;

                    if (localVarElement > 0)
                    {
                        element = localVarElement;
                    }

                    switch (static_cast<xi::Element>(element))
                    {
                        case xi::Element::Fire:
                            ability = xi::JobAbility::Unda;
                            break;
                        case xi::Element::Ice:
                            ability = xi::JobAbility::Ignis;
                            break;
                        case xi::Element::Wind:
                            ability = xi::JobAbility::Gelus;
                            break;
                        case xi::Element::Earth:
                            ability = xi::JobAbility::Flabra;
                            break;
                        case xi::Element::Thunder:
                            ability = xi::JobAbility::Tellus;
                            break;
                        case xi::Element::Water:
                            ability = xi::JobAbility::Sulpor;
                            break;
                        case xi::Element::Light:
                            ability = xi::JobAbility::Tenebrae;
                            break;
                        case xi::Element::Dark:
                            ability = xi::JobAbility::Lux;
                            break;
                        default:
                            ability = xi::JobAbility::Ignis;
                            break;
                    }
                    executedAnyAction = controller->Ability(target->entityId(), std::to_underlying(ability)) || executedAnyAction;
                }
            }
            else if (action.reaction == G_REACTION::PACT)
            {
                // (2026-11-30) ask the squad Summoner code (squad_summoner.lua S.requestFromEngine) to have the avatar use this
                // pact on the rule's target; it answers in SQUAD_PACT_ACCEPTED at once (squad_pact_rule.h)
                if (target != nullptr)
                {
                    const auto ruleIndex = static_cast<uint32>(&gambit - gambits.data()) + 1;
                    POwner->SetLocalVar("SQUAD_PACT_ACCEPTED", 0);
                    POwner->PAI->EventHandler.triggerListener("SQUAD_PACT_REQUEST", POwner, target, static_cast<uint32>(action.select_arg), ruleIndex);
                    const auto outcome = squad::pactrule::AfterRequest(POwner->GetLocalVar("SQUAD_PACT_ACCEPTED") != 0);
                    executedAnyAction  = outcome.executed || executedAnyAction;
                    pactOnly           = pactOnly && !outcome.usesTurn;
                }
            }
            else if (action.reaction == G_REACTION::ITEM)
            {
                // (2026-12-03, D14) ask squad_item_rule.lua to use the item on the mate; it answers in SQUAD_ITEM_USED at once
                // (1 = used: the item is gone and the mate's turn with it; 0 = it has none, or nothing to use it for)
                const auto ruleIndex = static_cast<uint32>(&gambit - gambits.data()) + 1;
                POwner->SetLocalVar("SQUAD_ITEM_USED", 0);
                // (2026-12-12) the rule's target last: a Trust's listener reads (mate, itemId) and never sees it
                POwner->PAI->EventHandler.triggerListener("SQUAD_ITEM_REQUEST", POwner, static_cast<uint32>(action.select_arg), ruleIndex, target != nullptr ? target : POwner);
                executedAnyAction = POwner->GetLocalVar("SQUAD_ITEM_USED") != 0 || executedAnyAction;
            }
            else if (action.reaction == G_REACTION::PET)
            {
                // (Gambits-only plan, phase 2c) ask squad_pet_rule.lua to carry the pet command out; it answers in
                // SQUAD_PET_DONE at once (1 = done: the rule's wait starts; 0 = not now: no pet to call, on recast ...)
                const auto ruleIndex = static_cast<uint32>(&gambit - gambits.data()) + 1;
                POwner->SetLocalVar("SQUAD_PET_DONE", 0);
                POwner->PAI->EventHandler.triggerListener("SQUAD_PET_REQUEST", POwner, static_cast<uint32>(action.select_arg), ruleIndex);
                executedAnyAction = POwner->GetLocalVar("SQUAD_PET_DONE") != 0 || executedAnyAction;
            }
            else if (action.reaction == G_REACTION::WS)
            {
                // (Gambits-only plan, phase 2b) the rule's conditions said when; pick the weapon skill and use it
                RequestRuleAmmo(0); // (2026-12-12) a ranged weapon skill goes with the usual ammunition
                const bool usedSkill = TryRuleWeaponSkill(action);
                if (usedSkill)
                {
                    WithdrawSataAfterWeaponSkill(POwner->GetBattleTarget());
                }

                executedAnyAction = usedSkill || executedAnyAction;
            }
            else if (action.reaction == G_REACTION::MS)
            {
                if (action.select == G_SELECT::SPECIFIC)
                {
                    executedAnyAction = controller->MobSkill(target->entityId(), static_cast<xi::MobSkill>(action.select_arg), std::nullopt) || executedAnyAction;
                }
            }
            else if (action.reaction == G_REACTION::ANIM_STRING)
            {
                static constexpr std::array<const char*, 5> animationList = {
                    "sp00",
                    "sp10",
                    "sp20",
                    "sp30",
                    "sp40"
                };

                if (POwner->loc.zone == nullptr || !Master() || m_Host->IsFollowingPath())
                {
                    continue;
                }

                if (action.select == G_SELECT::RANDOM_ANIMATION)
                {
                    // action.select_arg is the number of animations to include from the animationList.
                    // Clamp to [1, animationList.size()].
                    size_t usableCount = static_cast<size_t>(action.select_arg);
                    usableCount        = std::clamp<size_t>(usableCount, 1, animationList.size());

                    const auto  randomIndex = xirand::GetRandomNumber<size_t>(0, usableCount);
                    const auto* animString  = animationList[randomIndex];

                    POwner->loc.zone->PushPacket(
                        POwner,
                        CHAR_INRANGE,
                        std::make_unique<GP_SERV_COMMAND_SCHEDULOR>(POwner, target, animString));

                    executedAnyAction = true;
                }
                else if (action.select == G_SELECT::SPECIFIC)
                {
                    size_t animIndex = static_cast<size_t>(action.select_arg);

                    if (animIndex >= animationList.size())
                    {
                        animIndex = xirand::GetRandomNumber<size_t>(0, 3);
                    }

                    const auto* animString = animationList[animIndex];

                    POwner->loc.zone->PushPacket(
                        POwner,
                        CHAR_INRANGE,
                        std::make_unique<GP_SERV_COMMAND_SCHEDULOR>(POwner, target, animString));

                    executedAnyAction = true;
                }
            }
        }

        // (2026-12-17) its spell does not reach from the Range the player chose: it steps in for it, and the rules after this one wait, as
        // after a cast
        if (!executedAnyAction && m_Host->WalkingToCast())
        {
            gambit.Note(note::Reason::Walking, tick);
            co_return;
        }

        // (alliances) an "in turn" rule acted: the other members leave this event to the owner for a moment
        if (executedAnyAction && gambit.in_turn)
        {
            ClaimTurn(gambit, target);
        }

        // XI: Forever Offline: count what an area rule did to this member (see areaRule above)
        if (executedAnyAction && areaRule && target != nullptr)
        {
            m_AreaGuard.Record(gambit.identifier, target->id, nowMs);
        }

        // XI: Forever Offline (F18): a "Wake to act" rule acted while the mate rested in a fight: it stands up for this action
        // only (2 = up for a Wake to act action). It stays out of the fight and only its Wake to act rules keep running
        // (trust_controller.cpp); squad.lua sits it down again once the action is over. Only an action that really started.
        if (executedAnyAction && wakeOnly)
        {
            POwner->SetLocalVar("SQUAD_REST_FIGHT_ON", 2);
            POwner->SetLocalVar("SQUAD_REST_WOKE", nowSeconds());
            POwner->animation = xi::Animation::None;
            POwner->updatemask |= UPDATE_HP;
        }

        // XI: Forever Offline (F21): a cast on an add reserves it for this mate for a moment, and counts toward the resist
        // backoff (a refused cast reserves nothing)
        // (2026-11-29) only a spell holds the add (the Sleep coordination it is for): a job ability holds nothing
        const bool spellRule = !gambit.actions.empty() && gambit.actions.front().reaction == G_REACTION::MA;
        if (executedAnyAction && targetType == G_TARGET::ENEMY_ADD && target != nullptr && spellRule)
        {
            namespace at = squad::addtarget;
            const auto now = static_cast<int64_t>(nowSeconds());
            target->SetLocalVar(at::VarBy, POwner->id);
            target->SetLocalVar(at::VarUntil, static_cast<uint32>(now + at::ReserveSeconds));
            if (!UsesPlans(POwner))
            {
                m_AddTries[target->id] = at::RecordTry(m_AddTries[target->id], now);
            }

            // (alliances, 2026-12-14) a sleep row on an add: the mark sleep safety reads, and "cannot sleep the X" once
            if (ally.party != 0 || ally.sleep != 0)
            {
                AfterSleepOnAdd(gambit, target, now);
            }
        }

        // XI: Forever Offline (2026-12-13): the rule's status for the Gambits editor (gambits_rule_note.h)
        const auto tried = note::WhenTried(executedAnyAction, passActed);
        if (tried == note::Reason::Used)
        {
            // (alliances, 2026-12-14) the status names what moved the target: the kill order, or "support ptN" putting that party
            // first for a rule left at its own party
            const auto* POwnChar  = dynamic_cast<CCharEntity*>(POwner);
            const bool  bySupport = target != nullptr && POwnChar != nullptr && ally.support >= 1 && ally.support <= 3 && gambit.scope_wide &&
                                    al::ScopeOf(gambit.scope) == al::Scope::Own && target->PParty != nullptr && target->PParty != POwnChar->PParty &&
                                    PartyNumber(target->PParty) == ally.support;
            const auto  name      = [&]() -> std::string
            {
                if (target == nullptr)
                {
                    return "";
                }

                if (byKillOrder)
                {
                    return fmt::format("{} (kill order)", target->getName());
                }

                if (byKeepAsleep)
                {
                    return fmt::format("{} (kept asleep)", target->getName());
                }

                if (bySupport)
                {
                    return fmt::format("{} (support pt{})", target->getName(), ally.support);
                }

                return std::string(target->getName());
            }();
            gambit.NoteUsed(tick, name);
        }
        else
        {
            gambit.Note(tried, tick);
        }

        // If we executed any action and the gambit has a retry_delay, set last_used
        if (executedAnyAction && gambit.retry_delay != 0)
        {
            gambit.last_used = tick;
        }

        if (executedAnyAction)
        {
            const CBattleEntity* PTimed = PMatched;
            if (ruleSpell.has_value() && ruleSpell->radius > 0.0f)
            {
                PTimed = nullptr; // (an area action: the whole party had it)
            }

            StartTimer(gambit, PTimed);
        }
        // (2026-11-30) a rule of Blood Pacts only leaves the mate's turn free: its avatar acts (squad_pact_rule.h)
        passActed = passActed || (executedAnyAction && !pactOnly);
    }

    // Re-evaluate all conditions on the first eligible tick if no other action won.
    // The cadence gate above tests tick + position_offset against this deadline.
    if (rangedReady && !passActed)
    {
        m_lastAction = std::min(m_lastAction, *rangedReady + position_offset);
    }
}

// XI: Forever Offline: does a member have a party role (bit 1 tank, 2 melee, 4 caster, 8 ranged)? A party role set with
// !squad partyrole decides; else the main job. The role targets (Bard role targeting) and the IN_ROLE_* conditions use it.
auto CGambitsContainer::InRole(const CBattleEntity* PMember, uint8 bit) const -> bool
{
    if (PMember == nullptr)
    {
        return false;
    }

    // (2026-12-01) one role per main job, or the roles set for the member (several possible): squad_party_role.h
    return squad::partyrole::Has(squadRole(const_cast<CBattleEntity*>(PMember)), static_cast<uint8_t>(PMember->GetMJob()), bit);
}

// XI: Forever Offline (2026-12-13, squad_fallen_target.h) the fallen party members this spell can go on now: those it reaches
// first, then those the caster can walk to, each in party order
auto CGambitsContainer::PickFallen(const CSpell* PSpell, const std::vector<CBattleEntity*>& members) -> std::vector<CBattleEntity*>
{
    namespace sf = squad::fallen;
    std::vector<CBattleEntity*> inReach;
    std::vector<CBattleEntity*> toWalk;
    if (PSpell == nullptr)
    {
        return inReach;
    }

    const uint32 now        = nowSeconds();
    const auto   forTheDead = [](const CSpell* PCast)
    {
        return PCast != nullptr && (PCast->getValidTarget() & xi::TargetType::PlayerDead) != xi::TargetType::None;
    };

    // (someone, a player included, is casting one on this member; or asked to in party chat: bots.lua claims the target)
    const auto raiseComing = [&](const CBattleEntity* PFallen) -> bool
    {
        bool coming = PFallen->GetLocalVar("GAMBIT_CLAIM_UNTIL") > now && PFallen->GetLocalVar("GAMBIT_CLAIM_BY") != POwner->id &&
                      PFallen->GetLocalVar("GAMBIT_CLAIM_FAMILY") == static_cast<uint32>(xi::SpellFamily::Raise);
        // (alliances: anyone of the alliance casting one on it counts)
        ForOwnAlliance([&](CBattleEntity* PMember)
                       {
                           if (!coming && PMember != POwner && PMember->PAI->IsCurrentState<CMagicState>())
                           {
                               auto* PState = static_cast<CMagicState*>(PMember->PAI->GetCurrentState());
                               coming       = forTheDead(PState->GetSpell()) && PState->target().resolve() == PFallen;
                           }
                       });
        return coming;
    };

    // (alliances: the members the rule's scope means, ScopeMembers; the owner's own party for a rule without one)
    for (auto* PMember : members)
    {
        if (PMember == POwner || !PMember->isDead())
        {
            continue;
        }

        // (soak 2026-12-14: a second Raise was cast on a member that had just taken the first) one that took its Raise has
        // its HP back and is getting up: it still counts as dead until that has played, with no Raise waiting any more
        const auto* PChar = dynamic_cast<const CCharEntity*>(PMember);
        const auto* PMob  = dynamic_cast<const CMobEntity*>(PMember);
        sf::Facts   facts;
        facts.dead         = true;
        facts.sameZone     = PMember->loc.zone == POwner->loc.zone;
        facts.raisable     = PChar != nullptr || (PMob != nullptr && (PMob->m_Behavior & xi::Behavior::Raisable) != xi::Behavior::None);
        facts.raiseWaiting = PChar != nullptr && (PChar->m_hasRaise != 0 || PChar->m_hasTractor != 0);
        facts.raiseComing  = raiseComing(PMember);
        facts.otherWalks   = PMember->GetLocalVar("GAMBIT_FALLEN_UNTIL") > now && PMember->GetLocalVar("GAMBIT_FALLEN_BY") != POwner->id;
        facts.leftAlone    = POwner->GetLocalVar("GAMBIT_RAISE_SKIP") == PMember->id && POwner->GetLocalVar("GAMBIT_RAISE_SKIP_UNTIL") > now;
        facts.gettingUp    = PMember->health.hp > 0 && squad::alliance::SwitchedOn();
        facts.distance     = distance(POwner->loc.p, PMember->loc.p);
        facts.castReach    = RaiseReach(POwner, PMember, PSpell);
        facts.walkReach    = m_Host->FallenWalkReach();
        switch (sf::Judge(facts))
        {
            case sf::Pick::InReach:
                inReach.push_back(PMember);
                break;
            case sf::Pick::WalkTo:
                toWalk.push_back(PMember);
                break;
            case sf::Pick::No:
                break;
        }
    }

    inReach.insert(inReach.end(), toWalk.begin(), toWalk.end());
    return inReach;
}

auto CGambitsContainer::CheckTrigger(const CBattleEntity* triggerTarget, const Gambit_t& gambit, size_t predicateGroupIndex, PredicateGroup_t& predicateGroup, const bool dryRun) -> bool
{
    TracyZoneScoped;

    if (triggerTarget == nullptr)
    {
        return false;
    }

    auto*             controller = m_Host.get();
    std::vector<bool> predicateResults;

    // Iterate and collect results from all predicates in the group
    for (size_t predicateIndex = 0; predicateIndex < predicateGroup.predicates.size(); ++predicateIndex)
    {
        auto& predicate = predicateGroup.predicates[predicateIndex];

        // XI: Forever Offline (F22, 2026-11-27): a condition about another subject than the rule's target (squad_cond_subject.h):
        // the mate itself, or the mate's combat target. It is read on that subject; no subject there = false.
        if (const auto raw = static_cast<uint16_t>(predicate.condition); raw >= squad::condsubject::SubjectStep)
        {
            namespace cs            = squad::condsubject;
            const auto     subject  = cs::SubjectOf(raw);
            CBattleEntity* PSubject = subject == cs::Subject::Self ? static_cast<CBattleEntity*>(POwner) : CombatEnemy();
            if (subject == cs::Subject::Pet)
            {
                // (Gambits-only plan, phase 2c) the mate's own pet; none out: no subject, the condition is false
                PSubject = POwner->PPet;
            }
            if (subject == cs::Subject::EnemyTarget)
            {
                // (2026-12-01, Discord Neet / Jaymz) whom the mate's enemy is attacking: the enemy's own battle target
                PSubject = PSubject != nullptr && !PSubject->isDead() ? PSubject->GetBattleTarget() : nullptr;
            }
            PredicateGroup_t one(G_LOGIC::AND, { Predicate_t(static_cast<G_CONDITION>(cs::BaseOf(raw)), predicate.condition_arg) });
            predicateResults.push_back(!cs::UnknownSubject(raw) && PSubject != nullptr && !PSubject->isDead() &&
                                       CheckTrigger(PSubject, gambit, predicateGroupIndex, one, dryRun));
            continue;
        }

        switch (predicate.condition)
        {
            case G_CONDITION::ALWAYS:
            {
                predicateResults.push_back(true);
                continue;
            }
            case G_CONDITION::HPP_LT:
            {
                predicateResults.push_back(triggerTarget->GetHPP() < predicate.condition_arg);
                continue;
            }
            case G_CONDITION::HPP_GTE:
            {
                predicateResults.push_back(triggerTarget->GetHPP() >= predicate.condition_arg);
                continue;
            }
            case G_CONDITION::MPP_LT:
            {
                predicateResults.push_back(triggerTarget->GetMPP() < predicate.condition_arg);
                continue;
            }
            case G_CONDITION::MPP_GTE:
            {
                predicateResults.push_back(triggerTarget->GetMPP() >= predicate.condition_arg);
                continue;
            }
            case G_CONDITION::TP_LT:
            {
                predicateResults.push_back(triggerTarget->health.tp < (int16)predicate.condition_arg);
                continue;
            }
            case G_CONDITION::TP_GTE:
            {
                predicateResults.push_back(triggerTarget->health.tp >= (int16)predicate.condition_arg);
                continue;
            }
            case G_CONDITION::STATUS:
            {
                predicateResults.push_back(HasStatusEffectTier(triggerTarget, predicate.condition_arg));
                continue;
            }
            case G_CONDITION::NOT_STATUS:
            {
                bool missing = !HasStatusEffectTier(triggerTarget, predicate.condition_arg);
                // (2026-12-08, "Refresh early") on a rule with that mark: also when the effect is about to run out
                if (!missing)
                {
                    if (const auto window = RefreshEarlyWindow(gambit); window.has_value())
                    {
                        missing = StatusRunsOutWithin(triggerTarget, predicate.condition_arg, *window);
                    }
                }

                predicateResults.push_back(missing);
                continue;
            }
            case G_CONDITION::REFRESH_EARLY:
            {
                predicateResults.push_back(true); // (a mark, read by NOT_STATUS above)
                continue;
            }
            case G_CONDITION::TIMER:
            {
                if (predicate.condition_arg == 0)
                {
                    predicateResults.push_back(true);
                    continue;
                }

                const auto interval = std::chrono::seconds(predicate.condition_arg);
                const auto now      = timer::now();

                // true at first, then once the interval has passed since the rule last acted (StartTimer): looking at the rule only
                // reads the window. A rule with a chance (RANDOM) rolls once per interval: there the look itself starts it, unless
                // another member asks (dryRun, review E1).
                const bool readOnly = dryRun || !hasCondition(gambit, G_CONDITION::RANDOM);
                predicateResults.push_back(squad::alliance::TimerWindow(m_timerConditionLastTrigger, timerKey(gambit, nullptr), now, interval, true) &&
                                           squad::alliance::TimerWindow(m_timerConditionLastTrigger, timerKey(gambit, triggerTarget), now, interval, readOnly));
                continue;
            }
            case G_CONDITION::JA_ON_COOLDOWN:
            {
                // XI: Forever Offline: true while the mate cannot use that ability yet because of its recast. Before, this
                // tested the ability's fixed recast time (always true for any ability with a recast) and crashed on an
                // unknown id. (squad audit N5) It asks IsAbilityOnRecast, the check CTrustController::Ability uses: the
                // ability's own recast for every trust and, for a squad mate, also a player's shared recast group and
                // charges (one Phantom Roll puts every roll on cooldown; Quick Draw only with no charge left).
                const auto* PAbility = predicate.condition_arg != 0 ? ability::GetAbility(static_cast<xi::JobAbility>(predicate.condition_arg)) : nullptr;
                predicateResults.push_back(PAbility != nullptr && POwner->PRecastContainer != nullptr &&
                                           m_Host->IsAbilityOnRecast(const_cast<CAbility*>(PAbility)));
                continue;
            }
            case G_CONDITION::JA_READY:
            {
                // XI: Forever Offline (2026-12-16) JA_ON_COOLDOWN turned round: the ability's recast (its own, or a player's shared
                // group or charges for a squad mate) is not running. False for an unknown id. An ability the mate does not have is
                // "ready" here: the rule's own action is still checked when it is used.
                const auto* PAbility = predicate.condition_arg != 0 ? ability::GetAbility(static_cast<xi::JobAbility>(predicate.condition_arg)) : nullptr;
                predicateResults.push_back(PAbility != nullptr && POwner->PRecastContainer != nullptr &&
                                           !m_Host->IsAbilityOnRecast(const_cast<CAbility*>(PAbility)));
                continue;
            }
            case G_CONDITION::HAS_MP:
            {
                predicateResults.push_back(triggerTarget->GetMaxMP() > 0);
                continue;
            }
            case G_CONDITION::HAS_MP_MPP_LT:
            {
                predicateResults.push_back(triggerTarget->GetMaxMP() > 0 && triggerTarget->GetMPP() < predicate.condition_arg);
                continue;
            }
            case G_CONDITION::HAS_MP_MPP_GTE:
            {
                predicateResults.push_back(triggerTarget->GetMaxMP() > 0 && triggerTarget->GetMPP() >= predicate.condition_arg);
                continue;
            }
            case G_CONDITION::MOD_LT:
            {
                // XI: Forever Offline (job expansion): e.g. Utsusemi shadows left (Mod::UTSUSEMI counts them down as they
                // absorb hits; the Copy Image effect's power does not change), Blink images (Mod::BLINK)
                const auto mod   = static_cast<xi::Mod>(predicate.condition_arg & 0xFFFF);
                const auto below = static_cast<int32>(predicate.condition_arg >> 16);
                predicateResults.push_back(triggerTarget->getMod(mod) < below);
                continue;
            }
            case G_CONDITION::LVL_LT:
            {
                predicateResults.push_back(triggerTarget->GetMLevel() < predicate.condition_arg);
                continue;
            }
            case G_CONDITION::LVL_GTE:
            {
                predicateResults.push_back(triggerTarget->GetMLevel() >= predicate.condition_arg);
                continue;
            }
            case G_CONDITION::HAS_RUNES:
            {
                bool hasRunes = !triggerTarget->StatusEffectContainer->GetAllRuneEffects().empty();
                predicateResults.push_back(hasRunes);
                continue;
            }
            case G_CONDITION::NO_MAX_RUNE:
            {
                auto maxRuneEffect = 1;
                bool canUseRunes   = true;

                if (POwner->GetMJob() == xi::Job::RUN)
                {
                    if (POwner->GetMLevel() >= 65)
                    {
                        maxRuneEffect = 3;
                    }
                    else if (POwner->GetMLevel() >= 35)
                    {
                        maxRuneEffect = 2;
                    }
                }

                if (triggerTarget->StatusEffectContainer->GetAllRuneEffects().size() >= maxRuneEffect)
                {
                    canUseRunes = false;
                }

                predicateResults.push_back(canUseRunes);
                continue;
            }
            case G_CONDITION::NO_SAMBA:
            {
                bool noSamba = true;
                if (triggerTarget->StatusEffectContainer->HasStatusEffect(xi::StatusEffect::DrainSamba) ||
                    triggerTarget->StatusEffectContainer->HasStatusEffect(xi::StatusEffect::HasteSamba))
                {
                    noSamba = false;
                }
                predicateResults.push_back(noSamba);
                continue;
            }
            case G_CONDITION::NO_STORM:
            {
                bool noStorm = true;
                // clang-format off
                    if (triggerTarget->StatusEffectContainer->HasStatusEffect(
                    {
                        xi::StatusEffect::Firestorm,
                        xi::StatusEffect::Hailstorm,
                        xi::StatusEffect::Windstorm,
                        xi::StatusEffect::Sandstorm,
                        xi::StatusEffect::Thunderstorm,
                        xi::StatusEffect::Rainstorm,
                        xi::StatusEffect::Aurorastorm,
                        xi::StatusEffect::Voidstorm,
                        xi::StatusEffect::FirestormIi,
                        xi::StatusEffect::HailstormIi,
                        xi::StatusEffect::WindstormIi,
                        xi::StatusEffect::SandstormIi,
                        xi::StatusEffect::ThunderstormIi,
                        xi::StatusEffect::RainstormIi,
                        xi::StatusEffect::AurorastormIi,
                        xi::StatusEffect::VoidstormIi,
                    }))
                    {
                        noStorm = false;
                    }
                // clang-format on
                predicateResults.push_back(noStorm);
                continue;
            }
            case G_CONDITION::PT_HAS_TANK:
            {
                predicateResults.push_back(PartyHasTank());
                continue;
            }
            case G_CONDITION::NOT_PT_HAS_TANK:
            {
                predicateResults.push_back(!PartyHasTank());
                continue;
            }
            case G_CONDITION::WAKE:
            {
                predicateResults.push_back(true); // (F18: only a marker)
                continue;
            }
            case G_CONDITION::OUT_OF_COMBAT:
            {
                // (2026-11-29) not in a fight: the mate is not engaged and you are not either (the out-of-combat pass)
                // (2026-11-30, the owner: after Call all, the WHM came out first and cast Protectra before the others were
                // there, then again for each one) not while the squad is still coming out: squad.lua's callMate sets
                // SQUAD_SETTLE_UNTIL on you (epoch seconds) a few seconds past each mate's arrival
                // XI: Forever Offline (2026-12-09, Discord Jaymz "Gambits: Parsing list wrong") nor while the party fights: a mate
                // called while the others fight and you have no weapon out stood and cast Protect before it joined in
                auto*      PMaster  = Master();
                const bool settling = PMaster != nullptr && PMaster->GetLocalVar("SQUAD_SETTLE_UNTIL") > nowSeconds();
                // (2026-12-10, Discord Jaymz) nor in a town: nothing to prepare for there (the owner: no switch)
                predicateResults.push_back(!settling && !PartyFighting() && !InTown());
                continue;
            }
            case G_CONDITION::ERASABLE:
            {
                predicateResults.push_back(triggerTarget->StatusEffectContainer->HasErasableEffect());
                continue;
            }
            case G_CONDITION::DISPELLABLE:
            {
                predicateResults.push_back(triggerTarget->StatusEffectContainer->HasDispelableEffect());
                continue;
            }
            case G_CONDITION::IMMUNE_TO:
            case G_CONDITION::NOT_IMMUNE_TO:
            {
                // XI: Forever Offline (2026-12-03, Discord Jaymz / Tetsu; S4) the subject's immunity (argument: xi.immunity bits,
                // e.g. Slow 0x80): a monster immune to it never takes it. A party member has no immunity list: never immune.
                // (2026-12-05, Discord arioch) Aspir: the undead are not marked with the Aspir bit, the spells check the ecosystem
                // instead (absorb_spell.lua, blue useDrainSpell): an undead monster counts as immune to Aspir here too
                const bool aspirUndead = (predicate.condition_arg & static_cast<uint32>(xi::Immunity::Aspir)) != 0 &&
                                         triggerTarget->m_EcoSystem == xi::Ecosystem::Undead;
                const bool immune = triggerTarget->objtype == TYPE_MOB && predicate.condition_arg != 0 &&
                                    (aspirUndead || const_cast<CBattleEntity*>(triggerTarget)->hasImmunity(static_cast<xi::Immunity>(predicate.condition_arg)));
                predicateResults.push_back(predicate.condition == G_CONDITION::IMMUNE_TO ? immune : !immune);
                continue;
            }
            case G_CONDITION::PHYSICAL_IMMUNE:
            case G_CONDITION::MAGIC_IMMUNE:
            {
                // (S4) it takes no physical / magic damage: the uncapped damage multiplier is -100 % (UDMGPHYS / UDMGMAGIC)
                const auto mod = predicate.condition == G_CONDITION::PHYSICAL_IMMUNE ? xi::Mod::UDMGPHYS : xi::Mod::UDMGMAGIC;
                predicateResults.push_back(triggerTarget->objtype == TYPE_MOB && const_cast<CBattleEntity*>(triggerTarget)->getMod(mod) <= -10000);
                continue;
            }
            case G_CONDITION::PHYSICAL_TAKES:
            case G_CONDITION::MAGIC_TAKES:
            {
                // (2026-12-05, Discord Jaymz) the opposite of PHYSICAL_IMMUNE / MAGIC_IMMUNE: it takes that damage (a monster
                // whose multiplier is above -100 %; partly resistant counts as taking it). Not a monster: always true.
                const auto mod = predicate.condition == G_CONDITION::PHYSICAL_TAKES ? xi::Mod::UDMGPHYS : xi::Mod::UDMGMAGIC;
                predicateResults.push_back(triggerTarget->objtype != TYPE_MOB || const_cast<CBattleEntity*>(triggerTarget)->getMod(mod) > -10000);
                continue;
            }
            case G_CONDITION::UNDER_TWO_HOUR:
            {
                // (2026-12-10, Discord Phenomffxi) the effect of a 2-hour ability is on the subject (squad_weakness.h); the
                // argument (the owner, 2026-12-10) is one 2-hour's effect id, 0 = any of them
                bool on = false;
                for (const auto id : squad::weakness::TwoHourEffects)
                {
                    if (squad::weakness::TwoHourWanted(predicate.condition_arg & 0xFFFF, id))
                    {
                        on = on || triggerTarget->StatusEffectContainer->HasStatusEffect(static_cast<xi::StatusEffect>(id));
                    }
                }

                predicateResults.push_back(on);
                continue;
            }
            case G_CONDITION::WEAK_TO:
            case G_CONDITION::RESISTS_TO:
            {
                // (2026-12-10, Discord arioch) the monster's family data for one damage type (squad_weakness.h)
                static const std::array<xi::Mod, 4> physical = { xi::Mod::SLASH_SDT, xi::Mod::PIERCE_SDT, xi::Mod::IMPACT_SDT, xi::Mod::HTH_SDT };
                static const std::array<xi::Mod, 8> elementSdt = {
                    xi::Mod::FIRE_SDT, xi::Mod::ICE_SDT, xi::Mod::WIND_SDT, xi::Mod::EARTH_SDT,
                    xi::Mod::THUNDER_SDT, xi::Mod::WATER_SDT, xi::Mod::LIGHT_SDT, xi::Mod::DARK_SDT,
                };
                static const std::array<xi::Mod, 8> elementRank = {
                    xi::Mod::FIRE_RES_RANK, xi::Mod::ICE_RES_RANK, xi::Mod::WIND_RES_RANK, xi::Mod::EARTH_RES_RANK,
                    xi::Mod::THUNDER_RES_RANK, xi::Mod::WATER_RES_RANK, xi::Mod::LIGHT_RES_RANK, xi::Mod::DARK_RES_RANK,
                };

                auto*        PMob = const_cast<CBattleEntity*>(triggerTarget);
                const uint32 type = predicate.condition_arg & 0xFFFF;
                int32        sdt  = 0;
                int32        rank = 0;
                bool         ok   = PMob->objtype == TYPE_MOB;
                if (type >= 1 && type <= 4)
                {
                    sdt = PMob->getMod(physical[type - 1]);
                }
                else if (type == 5)
                {
                    sdt = PMob->getMod(xi::Mod::UDMGMAGIC);
                }
                else if (type >= 6 && type <= 13)
                {
                    sdt  = PMob->getMod(elementSdt[type - 6]);
                    rank = PMob->getMod(elementRank[type - 6]);
                }
                else
                {
                    ok = false;
                }

                const bool hit = predicate.condition == G_CONDITION::WEAK_TO ? squad::weakness::IsWeak(sdt, rank) : squad::weakness::Resists(sdt, rank);
                predicateResults.push_back(ok && hit);
                continue;
            }
            case G_CONDITION::ALSO_OUT_OF_COMBAT:
            {
                // (2026-12-05) "Also out of combat": always true in a fight. Between fights (the out-of-combat pass) it waits,
                // as OUT_OF_COMBAT does, while the squad is still coming out (SQUAD_SETTLE_UNTIL, squad.lua callMate)
                auto*      PMaster  = Master();
                const bool fighting = PartyFighting(); // (2026-12-09: the party, as OUT_OF_COMBAT above)
                const bool settling = PMaster != nullptr && PMaster->GetLocalVar("SQUAD_SETTLE_UNTIL") > nowSeconds();
                predicateResults.push_back(fighting || (!settling && !InTown())); // (2026-12-10) not in a town between fights
                continue;
            }
            case G_CONDITION::ROLL_BELOW:
            case G_CONDITION::ROLL_BELOW_LUCKY:
            case G_CONDITION::ROLL_UNLUCKY:
            case G_CONDITION::ROLL_LUCKY:
            case G_CONDITION::ROLL_NOT_LUCKY:
            {
                // (2026-11-30, squad Corsair Gambits) the roll the target's Double-Up chance is for: corsair.lua corsairSetup puts
                // the roll's ability id in the chance's source type param and the roll's effect in its sub power; that roll
                // effect's sub power is the total (applyCorsairEffect)
                uint16 abilityId = 0;
                uint8  total     = 0;
                if (auto* PChance = triggerTarget->StatusEffectContainer->GetStatusEffect(xi::StatusEffect::DoubleUpChance); PChance != nullptr)
                {
                    if (auto* PRoll = triggerTarget->StatusEffectContainer->GetStatusEffect(static_cast<xi::StatusEffect>(PChance->GetSubPower())); PRoll != nullptr)
                    {
                        abilityId = static_cast<uint16>(PChance->GetSourceTypeParam());
                        total     = static_cast<uint8>(std::min<uint16>(PRoll->GetSubPower(), 255));
                    }
                }

                auto check = squad::roll::Check::Below;
                switch (predicate.condition)
                {
                    case G_CONDITION::ROLL_BELOW_LUCKY:
                        check = squad::roll::Check::BelowLucky;
                        break;
                    case G_CONDITION::ROLL_UNLUCKY:
                        check = squad::roll::Check::Unlucky;
                        break;
                    case G_CONDITION::ROLL_LUCKY:
                        check = squad::roll::Check::Lucky;
                        break;
                    case G_CONDITION::ROLL_NOT_LUCKY:
                        check = squad::roll::Check::NotLucky;
                        break;
                    default:
                        break;
                }

                predicateResults.push_back(squad::roll::Matches(check, abilityId, total, predicate.condition_arg & 0xFF));
                continue;
            }
            case G_CONDITION::IN_ROLE_TANK:
            case G_CONDITION::IN_ROLE_MELEE:
            case G_CONDITION::IN_ROLE_MAGE:
            case G_CONDITION::IN_ROLE_RANGED:
            case G_CONDITION::NOT_IN_ROLE_TANK:
            case G_CONDITION::NOT_IN_ROLE_MELEE:
            case G_CONDITION::NOT_IN_ROLE_MAGE:
            case G_CONDITION::NOT_IN_ROLE_RANGED:
            case G_CONDITION::IN_ROLE_HEALER:
            case G_CONDITION::NOT_IN_ROLE_HEALER:
            {
                // (2026-12-01, Discord Neet; "is not": the owner) the subject's party role. A monster has none: false either way.
                // (2026-12-03) Healer too
                namespace pr     = squad::partyrole;
                const auto  c    = predicate.condition;
                const bool  neg  = c == G_CONDITION::NOT_IN_ROLE_TANK || c == G_CONDITION::NOT_IN_ROLE_MELEE ||
                                  c == G_CONDITION::NOT_IN_ROLE_MAGE || c == G_CONDITION::NOT_IN_ROLE_RANGED || c == G_CONDITION::NOT_IN_ROLE_HEALER;
                const uint8 bit  = (c == G_CONDITION::IN_ROLE_TANK || c == G_CONDITION::NOT_IN_ROLE_TANK)       ? pr::Tank
                                   : (c == G_CONDITION::IN_ROLE_MELEE || c == G_CONDITION::NOT_IN_ROLE_MELEE)   ? pr::Melee
                                   : (c == G_CONDITION::IN_ROLE_MAGE || c == G_CONDITION::NOT_IN_ROLE_MAGE)     ? pr::Mage
                                   : (c == G_CONDITION::IN_ROLE_HEALER || c == G_CONDITION::NOT_IN_ROLE_HEALER) ? pr::Healer
                                                                                                                : pr::Ranged;
                const bool member = triggerTarget->objtype == TYPE_PC || triggerTarget->objtype == TYPE_TRUST || triggerTarget->objtype == TYPE_PET;
                predicateResults.push_back(member && (neg ? !InRole(triggerTarget, bit) : InRole(triggerTarget, bit)));
                continue;
            }
            case G_CONDITION::STATUS_FLAG:
            {
                predicateResults.push_back(triggerTarget->StatusEffectContainer->HasStatusEffectByFlag(static_cast<xi::StatusEffectFlag>(predicate.condition_arg)));
                continue;
            }
            case G_CONDITION::HAS_TOP_ENMITY:
            case G_CONDITION::NOT_HAS_TOP_ENMITY:
            {
                // XI: Forever Offline (2026-11-29): when the condition is read on a monster other than the mate's main target (an
                // "Add" rule: "Add: Not top enmity -> Provoke"), that monster's own enmity list decides. Before, it always read the
                // main target's, so an add rule tested the wrong monster. On anything else: the main target's, as before.
                // (2026-11-30, Discord Ruri) only a real monster: a trust is a CMobEntity too, so a Self / Self->Enemy rule read the
                // mate's own, empty list and both conditions were always false (trust_enmity_target.h ReadsFoeOwnList)
                const CBattleEntity* PTop = controller->GetTopEnmity();
                if (const auto* PFoe = dynamic_cast<const CMobEntity*>(triggerTarget);
                    PFoe != nullptr &&
                    trustenmity::ReadsFoeOwnList(PFoe->objtype == TYPE_MOB, PFoe == POwner->GetBattleTarget(), PFoe->PEnmityContainer != nullptr))
                {
                    PTop = PFoe->PEnmityContainer->GetHighestEnmity();
                }

                const bool mine = PTop != nullptr && PTop->targid == POwner->targid;
                predicateResults.push_back(PTop != nullptr && (predicate.condition == G_CONDITION::HAS_TOP_ENMITY ? mine : !mine));
                continue;
            }
            case G_CONDITION::HAS_PET:
            case G_CONDITION::NOT_HAS_PET:
            {
                // (Gambits-only plan, phase 2c) a living pet of the subject is out
                const auto* PPet = triggerTarget->PPet;
                const bool  has  = PPet != nullptr && !PPet->isDead();
                predicateResults.push_back(predicate.condition == G_CONDITION::HAS_PET ? has : !has);
                continue;
            }
            case G_CONDITION::PET_FIGHTS_ENEMY:
            case G_CONDITION::NOT_PET_FIGHTS_ENEMY:
            {
                // (Gambits-only plan, phase 2c) the subject's pet is / is not fighting the subject's enemy; both false without a
                // pet or without an enemy
                const auto* PPet   = triggerTarget->PPet;
                const auto* PFoe   = triggerTarget->GetBattleTarget();
                const bool  both   = PPet != nullptr && !PPet->isDead() && PFoe != nullptr && !PFoe->isDead();
                const bool  fights = both && PPet->GetBattleTarget() == PFoe;
                predicateResults.push_back(both && (predicate.condition == G_CONDITION::PET_FIGHTS_ENEMY ? fights : !fights));
                continue;
            }
            case G_CONDITION::PET_FAR_FROM_ENEMY:
            {
                // XI: Forever Offline (2026-12-27, the optional jobs) the subject's pet - a Geomancer's luopan, which never
                // moves - stands farther than N yalms from the enemy the subject fights: "Self: luopan farther than 15 ->
                // Full Circle", so the next Geo spell can set a new one. False without a pet or without an enemy.
                const auto* PPet = triggerTarget->PPet;
                const auto* PFoe = triggerTarget->GetBattleTarget();
                const bool  both = PPet != nullptr && !PPet->isDead() && PFoe != nullptr && !PFoe->isDead();
                predicateResults.push_back(both && distance(PPet->loc.p, PFoe->loc.p) > static_cast<float>(predicate.condition_arg));
                continue;
            }
            case G_CONDITION::NO_RUNE_FOR_CAST:
            {
                // XI: Forever Offline (2026-12-27, the optional jobs) the subject has no rune against the element its enemy last
                // cast. The element is seen while the enemy casts and kept in "[Gambit]CastElement" (as NEED_ELE_BAREFFECT
                // keeps it), where the action RUNE_DAY reads it. False until the enemy has cast something of an element.
                const auto* PFoe = triggerTarget->GetBattleTarget();
                if (PFoe != nullptr && !PFoe->isDead() && PFoe->PAI->IsCurrentState<CMagicState>())
                {
                    const auto* PSpell = static_cast<CMagicState*>(PFoe->PAI->GetCurrentState())->GetSpell();
                    if (PSpell != nullptr && PSpell->getElement() >= xi::Element::Fire && PSpell->getElement() <= xi::Element::Dark && !dryRun)
                    {
                        POwner->SetLocalVar("[Gambit]CastElement", std::to_underlying(PSpell->getElement()));
                    }
                }

                std::optional<xi::StatusEffect> fits = std::nullopt;
                switch (static_cast<xi::Element>(POwner->GetLocalVar("[Gambit]CastElement")))
                {
                    case xi::Element::Fire:
                        fits = xi::StatusEffect::Unda;
                        break;
                    case xi::Element::Ice:
                        fits = xi::StatusEffect::Ignis;
                        break;
                    case xi::Element::Wind:
                        fits = xi::StatusEffect::Gelus;
                        break;
                    case xi::Element::Earth:
                        fits = xi::StatusEffect::Flabra;
                        break;
                    case xi::Element::Thunder:
                        fits = xi::StatusEffect::Tellus;
                        break;
                    case xi::Element::Water:
                        fits = xi::StatusEffect::Sulpor;
                        break;
                    case xi::Element::Light:
                        fits = xi::StatusEffect::Tenebrae;
                        break;
                    case xi::Element::Dark:
                        fits = xi::StatusEffect::Lux;
                        break;
                    default:
                        break;
                }

                predicateResults.push_back(fits.has_value() && !triggerTarget->StatusEffectContainer->HasStatusEffect(fits.value()));
                continue;
            }
            case G_CONDITION::SC_PARTNER_READY:
            {
                // (Gambits-only plan, phase 2b) another party member is ready to close what this member opens now
                predicateResults.push_back(PotentialCloserReady(POwner->GetBattleTarget(), ruleWeaponSkill(gambit)));
                continue;
            }
            case G_CONDITION::NOT_IN_MELEE_REACH:
            case G_CONDITION::IN_MELEE_REACH:
            {
                // (ranged attacks as a Stock row) this member and its enemy: farther apart than its melee reach, or within it
                const auto* PFoe = CombatEnemy();
                if (PFoe == nullptr || PFoe->isDead())
                {
                    predicateResults.push_back(false);
                    continue;
                }

                // XI: Forever Offline (alliances, 2026-12-13, design 6.3: "check that it covers flying") a wyrm in the air stands
                // where it stood (Tiamat, Jormungand, Vrtra: the effect All Miss, every melee hit misses): out of melee reach
                // (2026-12-14) only with alliances switched on: off, the condition of before them
                const bool flying  = PFoe->StatusEffectContainer->HasStatusEffect(xi::StatusEffect::AllMiss) && squad::alliance::SwitchedOn();
                const bool inReach = !flying && distance(POwner->loc.p, PFoe->loc.p) <= POwner->GetMeleeRange(PFoe);
                predicateResults.push_back(predicate.condition == G_CONDITION::IN_MELEE_REACH ? inReach : !inReach);
                continue;
            }
            case G_CONDITION::SC_AVAILABLE:
            {
                // XI: Forever Offline (2026-12-09, Discord Jaymz "squad ws to fast", the owner: continue formed chains) an opening
                // (tier 0) or a formed level 1-2 skillchain that a weapon skill can still continue, once it is 3 s old (the
                // server's own rule, battleutils.cpp: earlier, a weapon skill only opens anew). Light / Darkness (tier 3+) end it.
                // Either counts only when one of the owner's weapon skills (the one the rule names, if it names one) closes it: any
                // other would replace it with a new opening, and the Magic Burst window of a formed one would be lost to the mages.
                auto*      PSCEffect = triggerTarget->StatusEffectContainer->GetStatusEffect(xi::StatusEffect::Skillchain);
                const bool open      = PSCEffect && PSCEffect->GetStartTime() + 3s < timer::now() && PSCEffect->GetTier() <= 2 &&
                                       ClosesWith(resonanceOf(PSCEffect), triggerTarget, ruleWeaponSkill(gambit));
                predicateResults.push_back(open);
                continue;
            }
            case G_CONDITION::NOT_SC_AVAILABLE:
            {
                auto* PSCEffect = triggerTarget->StatusEffectContainer->GetStatusEffect(xi::StatusEffect::Skillchain);
                predicateResults.push_back(PSCEffect == nullptr);
                continue;
            }
            case G_CONDITION::MB_AVAILABLE:
            {
                // XI: Forever Offline (job expansion): a formed skillchain, after a short reaction (was 3 s, the weapon
                // skill chaining rule; a burst has no such wait)
                auto* PSCEffect = triggerTarget->StatusEffectContainer->GetStatusEffect(xi::StatusEffect::Skillchain);
                predicateResults.push_back(PSCEffect && PSCEffect->GetStartTime() + MagicBurstReaction < timer::now() && PSCEffect->GetTier() > 0);
                continue;
            }
            case G_CONDITION::LUNGE_MB_AVAILABLE:
            {
                auto* PSCEffect     = triggerTarget->StatusEffectContainer->GetStatusEffect(xi::StatusEffect::Skillchain);
                bool  maybeUseLunge = false;

                if (PSCEffect && PSCEffect->GetStartTime() + MagicBurstReaction < timer::now() && PSCEffect->GetTier() > 0)
                {
                    xi::SkillchainType sc = static_cast<xi::SkillchainType>(PSCEffect->GetPower());

                    if (sc != xi::SkillchainType::None)
                    {
                        // Only consider tier 3 or 4 skillchains (Light/Dark are tier 3/4)
                        const auto tier = battleutils::GetSkillchainTier(sc);
                        if (tier >= 3)
                        {
                            // Match Light/Dark enums (covers Light, Light II, Darkness, Darkness II)
                            if (sc == xi::SkillchainType::Light || sc == xi::SkillchainType::LightIi)
                            {
                                if (POwner->StatusEffectContainer->HasStatusEffect(
                                        {
                                            xi::StatusEffect::Lux,
                                            xi::StatusEffect::Ignis,
                                            xi::StatusEffect::Flabra,
                                            xi::StatusEffect::Sulpor,
                                        }))
                                {
                                    maybeUseLunge = true;
                                }
                            }
                            else if (sc == xi::SkillchainType::Darkness || sc == xi::SkillchainType::DarknessIi)
                            {
                                if (POwner->StatusEffectContainer->HasStatusEffect(
                                        {
                                            xi::StatusEffect::Tenebrae,
                                            xi::StatusEffect::Tellus,
                                            xi::StatusEffect::Unda,
                                            xi::StatusEffect::Gelus,
                                        }))
                                {
                                    maybeUseLunge = true;
                                }
                            }
                        }
                    }
                }

                predicateResults.push_back(maybeUseLunge);
                continue;
            }
            case G_CONDITION::READYING_WS:
            {
                predicateResults.push_back(triggerTarget->PAI->IsCurrentState<CWeaponSkillState>());
                continue;
            }
            case G_CONDITION::READYING_MS:
            {
                predicateResults.push_back(triggerTarget->PAI->IsCurrentState<CMobSkillState>());
                continue;
            }
            case G_CONDITION::READYING_JA:
            {
                predicateResults.push_back(triggerTarget->PAI->IsCurrentState<CAbilityState>());
                continue;
            }
            case G_CONDITION::CASTING_MA:
            {
                predicateResults.push_back(triggerTarget->PAI->IsCurrentState<CMagicState>());
                continue;
            }
            case G_CONDITION::CASTING_DEBUFF:
            {
                // Check if the target is currently casting a debuff magic spell
                bool isDebuff = false;
                if (triggerTarget->PAI->IsCurrentState<CMagicState>())
                {
                    auto spell = static_cast<CMagicState*>(triggerTarget->PAI->GetCurrentState())->GetSpell();

                    if (spell->isDebuff())
                    {
                        isDebuff = true;
                    }
                }
                predicateResults.push_back(isDebuff);
                continue;
            }
            case G_CONDITION::CASTING_ELE_MA_AOE:
            {
                bool isAOE = false;
                if (triggerTarget->PAI->IsCurrentState<CMagicState>())
                {
                    auto spellElement  = static_cast<CMagicState*>(triggerTarget->PAI->GetCurrentState())->GetSpell()->getElement();
                    auto isElementalMA = spellElement >= xi::Element::Fire && spellElement <= xi::Element::Water;
                    auto spellAOEType  = static_cast<CMagicState*>(triggerTarget->PAI->GetCurrentState())->GetSpell()->getAOE();
                    if (isElementalMA && spellAOEType == xi::SpellAoe::Radial)
                    {
                        isAOE = true;
                    }
                }
                predicateResults.push_back(isAOE);
                continue;
            }
            case G_CONDITION::CASTING_MA_AOE:
            {
                // XI: Forever Offline (alliances, 2026-12-14) any spell that hits an area, whatever its element (Sleepga, Bindga ...)
                bool isAOE = false;
                if (triggerTarget->PAI->IsCurrentState<CMagicState>())
                {
                    const auto* PSpell = static_cast<CMagicState*>(triggerTarget->PAI->GetCurrentState())->GetSpell();
                    isAOE              = IsRealAreaSpell(PSpell); // (a monster's Blind, Cure or Sleep is single target)
                }
                predicateResults.push_back(isAOE);
                continue;
            }
            case G_CONDITION::READYING_MS_AOE:
            {
                // XI: Forever Offline (alliances, 2026-12-14) a TP move that hits an area or a cone (the mob skill data)
                bool isAOE = false;
                if (triggerTarget->PAI->IsCurrentState<CMobSkillState>())
                {
                    const auto* PSkill = static_cast<CMobSkillState*>(triggerTarget->PAI->GetCurrentState())->GetSkill();
                    isAOE              = PSkill != nullptr && squad::alliance::IsAreaMove(PSkill->getAoe());
                }
                predicateResults.push_back(isAOE);
                continue;
            }
            case G_CONDITION::NOT_FOUGHT:
            {
                // XI: Forever Offline (alliances, 2026-12-14) nobody of the alliance is on that monster (engaged, a damage spell or a
                // weapon skill on its way) and it is not the kill target: "Enemy add: not fought -> Sleep" never sleeps a fight
                // (a monster's pet too: an NM's avatar or beast is offered as an add)
                const bool isMob = (triggerTarget->objtype == TYPE_MOB || (triggerTarget->objtype == TYPE_PET && triggerTarget->allegiance == xi::Allegiance::Mob)) &&
                                   !triggerTarget->isDead();
                predicateResults.push_back(isMob && squad::alliance::NotFought(SomebodyFights(triggerTarget), KillTarget(ReadAlly()) == triggerTarget));
                continue;
            }
            case G_CONDITION::CASTING_ELEMENT_MA:
            {
                bool isElementalMA = false;
                if (triggerTarget->PAI->IsCurrentState<CMagicState>())
                {
                    auto spellElement = static_cast<CMagicState*>(triggerTarget->PAI->GetCurrentState())->GetSpell()->getElement();
                    isElementalMA     = spellElement >= xi::Element::Fire && spellElement <= xi::Element::Water;
                }
                predicateResults.push_back(isElementalMA);
                continue;
            }
            case G_CONDITION::CAST_ELE_MA_SELF:
            {
                bool isElementalMAOnSelf = false;
                if (triggerTarget->PAI->IsCurrentState<CMagicState>())
                {
                    const auto* PState        = static_cast<CMagicState*>(triggerTarget->PAI->GetCurrentState());
                    const auto  spellElement  = PState->GetSpell()->getElement();
                    const auto  isElementalMA = spellElement >= xi::Element::Fire && spellElement <= xi::Element::Water;
                    if (PState->target() == POwner && isElementalMA)
                    {
                        isElementalMAOnSelf = true;
                    }
                }
                predicateResults.push_back(isElementalMAOnSelf);
                continue;
            }
            case G_CONDITION::NEED_ELE_BAREFFECT:
            {
                bool needBarEffect = false;
                if (triggerTarget->PAI->IsCurrentState<CMagicState>())
                {
                    auto spellElement = static_cast<CMagicState*>(triggerTarget->PAI->GetCurrentState())->GetSpell()->getElement();

                    switch (spellElement)
                    {
                        case xi::Element::Fire:
                            needBarEffect = !POwner->StatusEffectContainer->HasStatusEffect(xi::StatusEffect::Barfire);
                            break;
                        case xi::Element::Ice:
                            needBarEffect = !POwner->StatusEffectContainer->HasStatusEffect(xi::StatusEffect::Barblizzard);
                            break;
                        case xi::Element::Wind:
                            needBarEffect = !POwner->StatusEffectContainer->HasStatusEffect(xi::StatusEffect::Baraero);
                            break;
                        case xi::Element::Earth:
                            needBarEffect = !POwner->StatusEffectContainer->HasStatusEffect(xi::StatusEffect::Barstone);
                            break;
                        case xi::Element::Thunder:
                            needBarEffect = !POwner->StatusEffectContainer->HasStatusEffect(xi::StatusEffect::Barthunder);
                            break;
                        case xi::Element::Water:
                            needBarEffect = !POwner->StatusEffectContainer->HasStatusEffect(xi::StatusEffect::Barwater);
                            break;
                        default:
                            needBarEffect = false;
                            spellElement  = battleutils::GetDayElement();
                            break;
                    }
                    if (!dryRun)
                    {
                        POwner->SetLocalVar("[Gambit]CastElement", std::to_underlying(spellElement));
                    }
                }
                predicateResults.push_back(needBarEffect);
                continue;
            }
            case G_CONDITION::IS_ECOSYSTEM:
            {
                predicateResults.push_back(triggerTarget->m_EcoSystem == static_cast<xi::Ecosystem>(predicate.condition_arg));
                continue;
            }
            case G_CONDITION::ENEMY_FAMILY:
            {
                // (F1) the rule's target when it is a monster, else the enemy this mate fights
                const auto* PEnemy = dynamic_cast<const CMobEntity*>(triggerTarget);
                if (PEnemy == nullptr)
                {
                    PEnemy = dynamic_cast<const CMobEntity*>(CombatEnemy());
                }

                predicateResults.push_back(PEnemy != nullptr && !PEnemy->isDead() && PEnemy->m_Family == static_cast<uint16>(predicate.condition_arg & 0xFFFF));
                continue;
            }
            case G_CONDITION::HATE_LT:
            case G_CONDITION::HATE_GTE:
            case G_CONDITION::HATE_LT_TANK:
            case G_CONDITION::MAIN_TANK_NOT_ON:
            case G_CONDITION::ENEMY_NAMED:
            case G_CONDITION::NOT_ENEMY_NAMED:
            case G_CONDITION::ENEMY_MOVE:
            {
                // (2026-12-13) as ENEMY_FAMILY: the rule's target when it is a monster, else the enemy this mate fights. A trust is
                // a CMobEntity too, so the type decides. No enemy = false for all of them.
                auto* PEnemy = dynamic_cast<CMobEntity*>(const_cast<CBattleEntity*>(triggerTarget));
                if (PEnemy == nullptr || PEnemy->objtype != TYPE_MOB)
                {
                    PEnemy = dynamic_cast<CMobEntity*>(CombatEnemy());
                }

                if (PEnemy == nullptr || PEnemy->objtype != TYPE_MOB || PEnemy->isDead())
                {
                    predicateResults.push_back(false);
                    continue;
                }

                if (predicate.condition == G_CONDITION::MAIN_TANK_NOT_ON)
                {
                    const auto tanks = ActingMainTanks(PEnemy);
                    const bool mine  = std::ranges::find(tanks, static_cast<const CBattleEntity*>(POwner)) != tanks.end();
                    predicateResults.push_back(mine || std::ranges::none_of(tanks, [PEnemy](const CBattleEntity* PTank)
                                                                            {
                                                                                return PTank->GetBattleTarget() == PEnemy;
                                                                            }));
                }
                else if (predicate.condition == G_CONDITION::HATE_LT || predicate.condition == G_CONDITION::HATE_GTE)
                {
                    int64 mine    = 0;
                    int64 highest = 0;
                    if (PEnemy->PEnmityContainer != nullptr)
                    {
                        for (const auto& [id, entry] : *PEnemy->PEnmityContainer->GetEnmityList())
                        {
                            if (!entry.active)
                            {
                                continue;
                            }

                            const int64 enmity = static_cast<int64>(entry.CE) + entry.VE;
                            highest            = std::max(highest, enmity);
                            if (id == POwner->id)
                            {
                                mine = enmity;
                            }
                        }
                    }

                    const auto percent = squad::enemyname::HatePercent(mine, highest);
                    const auto limit   = static_cast<int32>(predicate.condition_arg);
                    predicateResults.push_back(predicate.condition == G_CONDITION::HATE_LT ? percent < limit : percent >= limit);
                }
                else if (predicate.condition == G_CONDITION::HATE_LT_TANK)
                {
                    // XI: Forever Offline (alliances, 2026-12-14) against the tank's enmity on that monster (HateBelowTank)
                    const auto tanks = ActingMainTanks(PEnemy);
                    int64      mine  = 0;
                    int64      high  = 0;
                    int64      tank  = 0;
                    if (PEnemy->PEnmityContainer != nullptr)
                    {
                        for (const auto& [id, entry] : *PEnemy->PEnmityContainer->GetEnmityList())
                        {
                            if (!entry.active)
                            {
                                continue;
                            }

                            const int64 enmity = static_cast<int64>(entry.CE) + entry.VE;
                            high               = std::max(high, enmity);
                            if (id == POwner->id)
                            {
                                mine = enmity;
                            }

                            for (const auto* PTank : tanks)
                            {
                                if (PTank->id == id)
                                {
                                    tank = std::max(tank, enmity);
                                }
                            }
                        }
                    }

                    const bool selfIsTank = std::ranges::find(tanks, POwner) != tanks.end();
                    predicateResults.push_back(squad::alliance::HateBelowTank(selfIsTank, !tanks.empty(), mine, tank, high, static_cast<int32>(predicate.condition_arg)));
                }
                else if (predicate.condition == G_CONDITION::ENEMY_MOVE)
                {
                    bool seen = false;
                    if (PEnemy->PAI->IsCurrentState<CMobSkillState>())
                    {
                        const auto* PSkill = static_cast<CMobSkillState*>(PEnemy->PAI->GetCurrentState())->GetSkill();
                        seen               = PSkill != nullptr && squad::enemyname::IsNamed(const_cast<CMobSkill*>(PSkill)->getName(), predicate.condition_arg);
                    }
                    else if (PEnemy->PAI->IsCurrentState<CWeaponSkillState>())
                    {
                        const auto* PSkill = static_cast<CWeaponSkillState*>(PEnemy->PAI->GetCurrentState())->GetSkill();
                        seen               = PSkill != nullptr && squad::enemyname::IsNamed(const_cast<CWeaponSkill*>(PSkill)->getName(), predicate.condition_arg);
                    }

                    predicateResults.push_back(seen);
                }
                else
                {
                    const bool named = squad::enemyname::IsNamed(PEnemy->packetName, predicate.condition_arg) ||
                                       squad::enemyname::IsNamed(PEnemy->name, predicate.condition_arg);
                    predicateResults.push_back(predicate.condition == G_CONDITION::ENEMY_NAMED ? named : !named);
                }

                continue;
            }
            case G_CONDITION::RULE_SCOPE:
            case G_CONDITION::TACTIC_IN:
            case G_CONDITION::TACTIC_NOT:
            case G_CONDITION::IN_TURN:
            case G_CONDITION::FREE_TWO_HOUR:
            {
                predicateResults.push_back(true); // (alliances: marks; AddGambit keeps them on the rule and takes them out)
                continue;
            }
            case G_CONDITION::ENEMY_WATCH:
            case G_CONDITION::ENEMY_EFFECTS:
            case G_CONDITION::ENEMY_KILL_NEXT:
            {
                // XI: Forever Offline (alliances, 2026-12-13, design 6.3). The enemy as for ENEMY_FAMILY: the rule's target when
                // it is a monster, else the monster this member fights. No enemy = false for all of them.
                auto* PEnemy = dynamic_cast<CMobEntity*>(const_cast<CBattleEntity*>(triggerTarget));
                if (PEnemy == nullptr || PEnemy->objtype != TYPE_MOB)
                {
                    PEnemy = dynamic_cast<CMobEntity*>(CombatEnemy());
                }

                if (PEnemy == nullptr || PEnemy->objtype != TYPE_MOB || PEnemy->isDead())
                {
                    predicateResults.push_back(false);
                    continue;
                }

                if (predicate.condition == G_CONDITION::ENEMY_WATCH)
                {
                    // what it starts now, by name: a TP move readied, a weapon skill, a spell, an ability. The names of the
                    // watchlist are local vars on the member (gambits_member.lua: "ALLY_WL_<list>_<name>", both as hashes).
                    std::string started;
                    if (PEnemy->PAI->IsCurrentState<CMobSkillState>())
                    {
                        if (auto* PSkill = static_cast<CMobSkillState*>(PEnemy->PAI->GetCurrentState())->GetSkill(); PSkill != nullptr)
                        {
                            started = PSkill->getName();
                        }
                    }
                    else if (PEnemy->PAI->IsCurrentState<CWeaponSkillState>())
                    {
                        if (auto* PSkill = static_cast<CWeaponSkillState*>(PEnemy->PAI->GetCurrentState())->GetSkill(); PSkill != nullptr)
                        {
                            started = PSkill->getName();
                        }
                    }
                    else if (PEnemy->PAI->IsCurrentState<CMagicState>())
                    {
                        if (auto* PSpell = static_cast<CMagicState*>(PEnemy->PAI->GetCurrentState())->GetSpell(); PSpell != nullptr)
                        {
                            started = PSpell->getName();
                        }
                    }
                    else if (PEnemy->PAI->IsCurrentState<CAbilityState>())
                    {
                        if (auto* PAbility = static_cast<CAbilityState*>(PEnemy->PAI->GetCurrentState())->GetAbility(); PAbility != nullptr)
                        {
                            started = PAbility->getName();
                        }
                    }

                    const auto nameHash = squad::enemyname::HashName(started);
                    predicateResults.push_back(nameHash != 0 && predicate.condition_arg != 0 &&
                                               POwner->GetLocalVar(fmt::format("ALLY_WL_{}_{}", predicate.condition_arg, nameHash)) != 0);
                }
                else if (predicate.condition == G_CONDITION::ENEMY_EFFECTS)
                {
                    bool has = false;
                    for (uint32 slot = 0; slot < squad::alliance::EffectSlots; ++slot)
                    {
                        const auto effect = squad::alliance::EffectAt(predicate.condition_arg, slot);
                        has               = has || (effect != 0 && PEnemy->StatusEffectContainer->HasStatusEffect(static_cast<xi::StatusEffect>(effect)));
                    }

                    predicateResults.push_back(has);
                }
                else
                {
                    predicateResults.push_back(KillTarget(ReadAlly()) == PEnemy); // ENEMY_KILL_NEXT
                }

                continue;
            }
            case G_CONDITION::ENEMY_ECOSYSTEM:
            case G_CONDITION::NOT_ENEMY_ECOSYSTEM:
            {
                // (2026-11-29) as ENEMY_FAMILY: the rule's target when it is a monster, else the enemy this mate fights
                // (2026-12-06) NOT_ENEMY_ECOSYSTEM: that enemy is of another ecosystem; no enemy = false for both
                const auto* PEnemy = dynamic_cast<const CMobEntity*>(triggerTarget);
                if (PEnemy == nullptr)
                {
                    PEnemy = dynamic_cast<const CMobEntity*>(CombatEnemy());
                }

                const bool is   = predicate.condition == G_CONDITION::ENEMY_ECOSYSTEM;
                const bool same = PEnemy != nullptr && static_cast<uint32>(PEnemy->m_EcoSystem) == (predicate.condition_arg & 0xFFFF);
                predicateResults.push_back(PEnemy != nullptr && !PEnemy->isDead() && (is ? same : !same));
                continue;
            }
            case G_CONDITION::PARTY_COUNT:
            {
                // (F2) e.g. "2 or more party members asleep -> Curaga", else "-> Cure"
                const uint32 filter    = predicate.condition_arg & 0xFFFF;
                const int    threshold = static_cast<int>((predicate.condition_arg >> 16) & 0xFF);
                const int    op        = static_cast<int>((predicate.condition_arg >> 24) & 0x7);
                int          count     = 0;
                if (Master() != nullptr)
                {
                    // clang-format off
                    ForOwnParty([&](CBattleEntity* PMember) // (alliances: the owner's own party)
                    {
                        if (PMember == nullptr || !PMember->isAlive() || PMember->loc.zone != POwner->loc.zone ||
                            distance(PMember->loc.p, POwner->loc.p) > PartyCountReach)
                        {
                            return;
                        }

                        bool matches = filter == 0;
                        if (filter > PartyCountHpBelow && filter < PartyCountHpBelow + 100)
                        {
                            // (2026-11-29) "3 or more members below 40% HP -> Curaga": the members below that HP %
                            matches = PMember->GetHPP() < static_cast<uint8>(filter - PartyCountHpBelow);
                        }
                        else if (filter == PartyCountAsleep)
                        {
                            matches = PMember->StatusEffectContainer->HasStatusEffect({ xi::StatusEffect::SleepI, xi::StatusEffect::SleepIi, xi::StatusEffect::Lullaby });
                        }
                        else if (filter != 0)
                        {
                            matches = PMember->StatusEffectContainer->HasStatusEffect(static_cast<xi::StatusEffect>(filter));
                        }

                        count += matches ? 1 : 0;
                    });
                    // clang-format on
                }

                predicateResults.push_back(squad::threat::CountMatches(count, op, threshold));
                continue;
            }
            case G_CONDITION::ENEMY_COUNT:
            {
                // (F2) e.g. "3 or more monsters above 30% HP around the target -> Stonega", else "-> Stone"
                const int    hpAbove   = static_cast<int>(predicate.condition_arg & 0xFF);
                const float  radius    = ((predicate.condition_arg >> 8) & 0xFF) != 0 ? static_cast<float>((predicate.condition_arg >> 8) & 0xFF) : 10.0f;
                const int    threshold = static_cast<int>((predicate.condition_arg >> 16) & 0xFF);
                const int    op        = static_cast<int>((predicate.condition_arg >> 24) & 0x7);
                int          count     = 0;
                auto*        PMaster   = Master();
                // XI: Forever Offline (alliances, 2026-12-14) a rule on an add counts around that add: "another add near it ->
                // Sleepga" (the Stock BLM). Every other rule counts around the mate's own enemy, as before.
                const auto* PEnemy = [&]() -> const CBattleEntity*
                {
                    // (2026-12-14: with alliances switched off, around its own enemy as before them)
                    if (gambit.target_selector == G_TARGET::ENEMY_ADD && triggerTarget->objtype == TYPE_MOB && squad::alliance::SwitchedOn())
                    {
                        return triggerTarget;
                    }

                    return CombatEnemy();
                }();
                // (2026-12-14, soak S) around an add only the adds an area sleep is for count: the add itself and other awake ones
                // nobody fights (not a monster already asleep, not the fight)
                // (2026-12-15: with alliances switched off every monster counts, as before)
                const bool onAdd = PEnemy != nullptr && PEnemy == triggerTarget && gambit.target_selector == G_TARGET::ENEMY_ADD && squad::alliance::SwitchedOn();
                if (PMaster != nullptr && PEnemy != nullptr && !PEnemy->isDead())
                {
                    // For an area sleep, count only enemies this particular spell can put to sleep.
                    CSpell* PSample = nullptr;
                    if (onAdd && !gambit.actions.empty())
                    {
                        PSample = RuleSpellSample(gambit.actions.front());
                    }

                    const bool areaSleep = IsRealAreaSpell(PSample) && IsSleepSpell(PSample);
                    for (auto* PFoe : Foes(PEnemy->loc.p, radius))
                    {
                        if (onAdd && PFoe != PEnemy && (IsAsleep(PFoe) || SomebodyFights(PFoe)))
                        {
                            continue;
                        }

                        if (areaSleep && SleepNeverLands(PFoe, SleepKindOf(PSample)))
                        {
                            continue;
                        }

                        count += PFoe->GetHPP() > hpAbove ? 1 : 0;
                    }
                }

                predicateResults.push_back(squad::threat::CountMatches(count, op, threshold));
                continue;
            }
            case G_CONDITION::RANDOM:
            {
                // (alliances, review E1) asked by another member: a roll could go its way (as TryTrustSkill's dry run counts it)
                if (dryRun)
                {
                    predicateResults.push_back(predicate.condition_arg > 0);
                    continue;
                }

                predicateResults.push_back(xirand::GetRandomNumber<uint16>(100) < (int16)predicate.condition_arg);
                continue;
            }
            case G_CONDITION::HP_MISSING:
            {
                // XI: Forever Offline (2026-12-06, Discord blitz: endless cures under Curse) against the real max HP (gear, food,
                // Curse: GetMaxHP), as the HP % conditions are; health.maxhp is the base, so a cursed member at full HP still "missed" HP
                predicateResults.push_back((triggerTarget->GetMaxHP() - triggerTarget->health.hp) >= (int32)predicate.condition_arg);
                continue;
            }
            case G_CONDITION::SUB_ANIMATION:
            {
                predicateResults.push_back(triggerTarget->animationsub == predicate.condition_arg);
                continue;
            }
            case G_CONDITION::VAL_URIEL_CHECK:
            {
                bool  canUseUriel = false;
                auto* PMaster     = Master();
                auto* PMob        = dynamic_cast<CMobEntity*>(PMaster->GetBattleTarget());

                if (PMob != nullptr && PMob->PEnmityContainer != nullptr)
                {
                    bool masterHasEnmity         = PMob->PEnmityContainer->HasID(PMaster->id);
                    bool valHasEnmity            = PMob->PEnmityContainer->HasID(POwner->id);
                    bool valHasTopEnmity         = (controller->GetTopEnmity()) ? controller->GetTopEnmity()->targid == POwner->targid : false;
                    bool masterHasOffTargetAggro = false;

                    if (PMaster->PNotorietyContainer != nullptr && PMaster->PNotorietyContainer->hasEnmity())
                    {
                        for (auto it = PMaster->PNotorietyContainer->begin(); it != PMaster->PNotorietyContainer->end(); ++it)
                        {
                            if (masterHasOffTargetAggro)
                            {
                                break;
                            }

                            auto* PZoneMob = dynamic_cast<CMobEntity*>(*it);
                            if (!PZoneMob || !PZoneMob->isAlive())
                            {
                                continue;
                            }

                            if (distance(POwner->loc.p, PZoneMob->loc.p) > 10.0f)
                            {
                                continue;
                            }

                            const bool targetingMaster        = (PZoneMob->battleTarget() == PMaster);
                            const bool isMastersCurrentTarget = (PZoneMob->id == PMob->id);
                            const bool hostile                = (PZoneMob->allegiance != PMaster->allegiance);

                            if (targetingMaster && !isMastersCurrentTarget && hostile)
                            {
                                masterHasOffTargetAggro = true;
                            }
                        }
                    }

                    if ((masterHasEnmity && !valHasTopEnmity) || masterHasOffTargetAggro)
                    {
                        auto   timeNow          = std::chrono::system_clock::now();
                        uint32 lastUrielTime    = POwner->GetLocalVar("[Gambit]LastUrielTime");
                        auto   distanceToTarget = distance(POwner->loc.p, PMob->loc.p);

                        auto lastTimePoint = std::chrono::time_point<std::chrono::system_clock>(std::chrono::seconds(lastUrielTime));
                        auto timeDiff      = timeNow - lastTimePoint;
                        bool longCooldown  = (timeDiff >= std::chrono::seconds(30)); // Standard Cooldown
                        bool shortCooldown = (timeDiff >= std::chrono::seconds(5));  // New Target Cooldown

                        canUseUriel = (distanceToTarget <= 10.0f) &&
                                      ((valHasEnmity && longCooldown) || (!valHasEnmity && shortCooldown) || (masterHasOffTargetAggro && longCooldown));
                    }
                }
                predicateResults.push_back(canUseUriel);
                continue;
            }
            default:
            {
                predicateResults.push_back(false);
            }
        }
    }

    // Evaluate the group of predicates
    switch (predicateGroup.logic)
    {
        case G_LOGIC::AND:
        {
            return std::ranges::all_of(
                predicateResults,
                [](const bool result)
                {
                    return result;
                });
        }
        case G_LOGIC::OR:
        {
            return std::ranges::any_of(
                predicateResults,
                [](const bool result)
                {
                    return result;
                });
        }
        default:
            return false;
    }
}

// XI: Forever Offline (2026-11-23, gambits_sata.h): dryRun = only answer whether a weapon skill (or mob skill) would go
// now - the same triggers, choice and range - without using it, without the Sneak/Trick Attack hold and without a random
// roll (RANDOM counts as "may go" once its TP is reached). The two engine-specific choices (Ayame, August) answer yes.
auto CGambitsContainer::TryTrustSkill(const bool dryRun) -> bool
{
    TracyZoneScoped;

    auto* target = POwner->GetBattleTarget();

    if (!target)
    {
        return false;
    }

    // XI: Forever Offline (2026-12-06) why no weapon skill went, in the trace (GAMBIT_TRACE 2): bots never weapon-skilled and
    // nothing said why
    const bool traceWs = !dryRun && POwner->GetLocalVar("GAMBIT_TRACE") >= 2;
    if (traceWs && tp_skills.empty())
    {
        ShowInfo(fmt::format("[gambit] {} ws: no weapon skill in its list (trigger {})", POwner->getName(), static_cast<int>(tp_trigger)));
    }

    if (!dryRun)
    {
        // XI: Forever Offline (job expansion): a squad thief preparing Sneak Attack / Trick Attack keeps its TP for a moment
        if (HoldWeaponSkill(target))
        {
            if (traceWs)
            {
                ShowInfo(fmt::format("[gambit] {} ws: held for Sneak / Trick Attack", POwner->getName()));
            }

            return false;
        }
    }

    // XI: Forever Offline: the Gambits weapon skill settings have their own path; the triggers above keep theirs unchanged
    if (tp_trigger >= G_TP_TRIGGER::OPEN_AT_TP && tp_trigger <= G_TP_TRIGGER::AT_TP)
    {
        if (dryRun)
        {
            return TrySettingsTrustSkill(target, true);
        }

        return TrySettingsTrustSkill(target);
    }

    auto checkTPTrigger = [&]() -> bool
    {
        if (POwner->health.tp >= 3000)
        {
            return true;
        } // Go, go, go!

        switch (tp_trigger)
        {
            case G_TP_TRIGGER::ASAP:
            {
                return true;
            }
            case G_TP_TRIGGER::RANDOM:
            {
                bool result = false;
                // clang-format off
                if (tp_value <= 1000) // If the value provided by the script is missing or too low
                {
                    tp_value = 1000; // Apply the minimum TP Hold Threshold
                }
                if (POwner->health.tp >= tp_value && (dryRun || xirand::GetRandomNumber<uint16>(10000) < tp_value))
                {
                    result = true;
                }
                // clang-format on
                return result;
            }
            case G_TP_TRIGGER::OPENER:
            {
                bool result = false;
                // clang-format off
                ForOwnAlliance([&](CBattleEntity* PMember) // (alliances: a skillchain partner anywhere in the alliance)
                {
                    if (tp_value <= 1000) // If the value provided by the script is missing or too low
                    {
                        tp_value = 1000; // Apply the minimum TP Hold Threshold
                    }
                    if (PMember->health.tp >= tp_value && PMember != POwner)
                    {
                        result = true;
                    }
                });
                // clang-format on
                return result;
            }
            case G_TP_TRIGGER::CLOSER: // Hold TP indefinitely to close a SC.
            {
                auto* PSCEffect = target->StatusEffectContainer->GetStatusEffect(xi::StatusEffect::Skillchain);

                // TODO: ...and has a valid WS...

                return PSCEffect && PSCEffect->GetStartTime() + 3s < timer::now() && PSCEffect->GetTier() == 0;
            }
            case G_TP_TRIGGER::CLOSER_UNTIL_TP: // Will hold TP to close a SC, but WS immediately once specified value is reached.
            {
                if (tp_value <= 1500) // If the value provided by the script is missing or too low
                {
                    tp_value = 1500; // Apply the minimum TP Hold Threshold
                }
                if (POwner->health.tp >= tp_value) // tp_value reached
                {
                    return true; // Time to WS!
                }
                auto* PSCEffect = target->StatusEffectContainer->GetStatusEffect(xi::StatusEffect::Skillchain);

                // TODO: ...and has a valid WS...

                return PSCEffect && PSCEffect->GetStartTime() + 3s < timer::now() && PSCEffect->GetTier() == 0;
            }
            default:
            {
                return false;
            }
        }
    };

    Maybe<TrustSkill_t> chosen_skill;
    xi::SkillchainType  chosen_skillchain = xi::SkillchainType::None;
    if (checkTPTrigger() && !tp_skills.empty())
    {
        if (dryRun && (tp_select == G_SELECT::SPECIAL_AYAME || tp_select == G_SELECT::SPECIAL_AUGUST))
        {
            return true; // (named trusts only; August's choice also writes a local var)
        }

        switch (tp_select)
        {
            case G_SELECT::RANDOM:
            {
                auto* PSCEffect = target->StatusEffectContainer->GetStatusEffect(xi::StatusEffect::Skillchain);

                if (!PSCEffect) // Opener, if no skillchain available select a random ws
                {
                    // XI: Forever Offline (2026-12-05): not an area weapon skill on a lone monster (AreaWeaponSkillOk)
                    std::vector<TrustSkill_t> allowed;
                    for (const auto& skill : tp_skills)
                    {
                        if (AreaWeaponSkillOk(skill, target))
                        {
                            allowed.push_back(skill);
                        }
                    }

                    if (!allowed.empty()) // (option 1: only area weapon skills -> none, the TP is kept)
                    {
                        chosen_skill = xirand::GetRandomElement(allowed);
                    }
                    break;
                }

                // Closer, if a skillchain is available select a random ws that can close it, if multiple are available select the one that creates the best skillchain
                for (auto& skill : tp_skills)
                {
                    // XI: Forever Offline (job expansion): one type once a chain formed (Darkness II = 16 no longer splits)
                    std::list<xi::SkillchainType> resonanceProperties = resonanceOf(PSCEffect);

                    std::list<xi::SkillchainType> skillProperties;
                    skillProperties.emplace_back((xi::SkillchainType)skill.primary);
                    skillProperties.emplace_back((xi::SkillchainType)skill.secondary);
                    skillProperties.emplace_back((xi::SkillchainType)skill.tertiary);
                    if (xi::SkillchainType possible_skillchain = battleutils::FormSkillchain(resonanceProperties, skillProperties);
                        possible_skillchain != xi::SkillchainType::None && AreaWeaponSkillOk(skill, target)) // (2026-12-05: AreaWeaponSkillOk)
                    {
                        if (possible_skillchain >= chosen_skillchain)
                        {
                            chosen_skill      = skill;
                            chosen_skillchain = possible_skillchain;
                        }
                    }
                }
                break;
            }
            case G_SELECT::HIGHEST: // Form the best possible skillchain
            {
                auto* PSCEffect = target->StatusEffectContainer->GetStatusEffect(xi::StatusEffect::Skillchain);

                if (!PSCEffect) // Opener
                {
                    // TODO: This relies on the skills being passed in in some kind of correct order...
                    // Probably best to do this another way
                    chosen_skill = OpeningWeaponSkill(target); // (2026-12-05) the last one, not an area one on a lone monster
                    break;
                }

                // Closer
                for (auto& skill : tp_skills)
                {
                    // XI: Forever Offline (job expansion): one type once a chain formed (Darkness II = 16 no longer splits)
                    std::list<xi::SkillchainType> resonanceProperties = resonanceOf(PSCEffect);

                    std::list<xi::SkillchainType> skillProperties;
                    skillProperties.emplace_back((xi::SkillchainType)skill.primary);
                    skillProperties.emplace_back((xi::SkillchainType)skill.secondary);
                    skillProperties.emplace_back((xi::SkillchainType)skill.tertiary);
                    if (xi::SkillchainType possible_skillchain = battleutils::FormSkillchain(resonanceProperties, skillProperties);
                        possible_skillchain != xi::SkillchainType::None && AreaWeaponSkillOk(skill, target)) // (2026-12-05: AreaWeaponSkillOk)
                    {
                        if (possible_skillchain >= chosen_skillchain)
                        {
                            chosen_skill      = skill;
                            chosen_skillchain = possible_skillchain;
                        }
                    }
                }
                break;
            }
            case G_SELECT::SPECIAL_AYAME:
            {
                auto* PMaster                = Master();
                auto* PMasterController      = static_cast<CPlayerController*>(PMaster->PAI->GetController());
                auto* PMasterLastWeaponSkill = PMasterController->getLastWeaponSkill();

                if (PMasterLastWeaponSkill != nullptr)
                {
                    for (auto& skill : tp_skills)
                    {
                        std::list<xi::SkillchainType> resonanceProperties;
                        resonanceProperties.emplace_back((xi::SkillchainType)skill.primary);
                        resonanceProperties.emplace_back((xi::SkillchainType)skill.secondary);
                        resonanceProperties.emplace_back((xi::SkillchainType)skill.tertiary);

                        std::list<xi::SkillchainType> skillProperties;
                        skillProperties.emplace_back((xi::SkillchainType)PMasterLastWeaponSkill->getPrimarySkillchain());
                        skillProperties.emplace_back((xi::SkillchainType)PMasterLastWeaponSkill->getSecondarySkillchain());
                        skillProperties.emplace_back((xi::SkillchainType)PMasterLastWeaponSkill->getTertiarySkillchain());
                        if (xi::SkillchainType possible_skillchain = battleutils::FormSkillchain(resonanceProperties, skillProperties);
                            possible_skillchain != xi::SkillchainType::None)
                        {
                            if (possible_skillchain >= chosen_skillchain)
                            {
                                chosen_skill      = skill;
                                chosen_skillchain = possible_skillchain;
                            }
                        }
                    }
                }
                else
                {
                    chosen_skill = tp_skills.at(tp_skills.size() - 1);
                }

                break;
            }
            case G_SELECT::SPECIAL_AUGUST:
            {
                static const uint32                     NO_QUARTER  = 3658;
                static const std::unordered_set<uint32> daybreak_ws = { 3656, 3657 };
                static const std::unordered_set<uint32> regular_ws  = { 3653, 3654, 3655 };

                bool   maybeDaybreakActive = POwner->animationsub == 5; // Daybreak active is sub animation 5, retail does the same thing.
                uint32 lastSkillUsed       = POwner->GetLocalVar("[Gambit]LastDaybreakSkill");

                std::vector<TrustSkill_t> candidates;

                if (maybeDaybreakActive)
                {
                    // Only trigger No Quarter if the last skill used was ACTUALLY a Daybreak opener
                    if (daybreak_ws.contains(lastSkillUsed))
                    {
                        for (const auto& tskill : tp_skills)
                        {
                            if (tskill.skill_id == NO_QUARTER)
                            {
                                chosen_skill = tskill;
                                break;
                            }
                        }
                    }

                    // If we didn't pick No Quarter (either lastSkill was 0 or a regular skill)
                    if (!chosen_skill)
                    {
                        for (const auto& tskill : tp_skills)
                        {
                            if (daybreak_ws.contains(tskill.skill_id))
                            {
                                candidates.push_back(tskill);
                            }
                        }
                    }
                }
                else
                {
                    // Normal state: use standard rotation
                    for (const auto& tskill : tp_skills)
                    {
                        if (regular_ws.contains(tskill.skill_id))
                        {
                            candidates.push_back(tskill);
                        }
                    }
                    // Clear the localVar so the next Daybreak starts fresh
                    if (lastSkillUsed != 0)
                    {
                        POwner->SetLocalVar("[Gambit]LastDaybreakSkill", 0);
                    }
                }

                if (!candidates.empty() && !chosen_skill)
                {
                    chosen_skill = xirand::GetRandomElement(candidates);
                }

                // Only update the localVar if actually picked a skill
                applyTo(chosen_skill, [&](const TrustSkill_t& skill)
                        {
                            POwner->SetLocalVar("[Gambit]LastDaybreakSkill", skill.skill_id);
                        });

                break;
            }
            default:
            {
                break;
            }
        }
    }

    if (chosen_skill)
    {
        auto* controller = m_Host.get();
        if (chosen_skill->skill_type == G_REACTION::WS)
        {
            CWeaponSkill* PWeaponSkill = battleutils::GetWeaponSkill(chosen_skill->skill_id);
            if (PWeaponSkill == nullptr)
            {
                ShowError("G_REACTION::WS: PWeaponSkill was null.");
                return false;
            }

            if ((chosen_skill->valid_targets & xi::TargetType::Self) != xi::TargetType::None)
            {
                target = POwner;
            }
            else
            {
                target = POwner->GetBattleTarget();
                // XI: Forever Offline (beta polish): the weapon skill state spends the TP before CTrustEntity::OnWeaponSkillFinished
                // checks the range, so a weapon skill started too far away lost all TP. Wait (keep the TP) until in range.
                if (!InWeaponSkillRange(PWeaponSkill, target))
                {
                    return false;
                }

                if (SkillchainTooFresh(target))
                {
                    return false; // (2026-12-09) lands 3 s after the last one at the earliest, or it would not chain
                }

                if (WeaponSkillHeld(PWeaponSkill, target))
                {
                    return false; // (alliances: a hold call, sleep safety; the TP is kept)
                }
            }

            if (dryRun)
            {
                return true;
            }

            controller->WeaponSkill(target->entityId(), PWeaponSkill->getID());
        }
        else // Mobskill
        {
            if (dryRun)
            {
                return true;
            }

            if ((chosen_skill->valid_targets & xi::TargetType::Self) != xi::TargetType::None || (chosen_skill->valid_targets & xi::TargetType::PlayerParty) != xi::TargetType::None)
            {
                target = POwner;
            }
            else
            {
                target = POwner->GetBattleTarget();
            }
            controller->MobSkill(target->entityId(), static_cast<xi::MobSkill>(chosen_skill->skill_id), std::nullopt);
        }
        return true;
    }
    return false;
}

// XI: Forever Offline (2026-12-05, Discord Jaymz: "my PLD hit 49 and Circle Blade is all he uses now") an area weapon skill is
// never chosen by itself (the owner, option 1: it would wake slept adds and take hate from the tank on a link). Only a weapon
// skill the player picked for the mate (the list is then that one alone) may be one; trust mob skills are never held back.
auto CGambitsContainer::AreaWeaponSkillOk(const TrustSkill_t& skill, const CBattleEntity* target) const -> bool
{
    if (skill.skill_type != G_REACTION::WS || tp_skills.size() <= 1 || target == nullptr)
    {
        return true;
    }

    const CWeaponSkill* PWeaponSkill = battleutils::GetWeaponSkill(skill.skill_id);
    if (PWeaponSkill == nullptr)
    {
        return true;
    }

    if (PWeaponSkill->isAoE())
    {
        return false;
    }

    // (2026-12-06, Discord Rysan: a squad COR used Gust Slash at range instead of a gun weapon skill) out of melee reach, a
    // mate with ranged weapon skills on its list (squad.cpp limitWeaponSkills: the bow, gun or throwing weapon's) only uses
    // those. Gust Slash, Cyclone, Mistral Axe and Bora Axe reach 14 yalms (data/weapon_skills.yaml), so InWeaponSkillRange
    // alone let them through when one of them closed a skillchain best. In melee reach nothing changes.
    const auto isRangedType = [](const CWeaponSkill* PSkill)
    {
        const auto type = static_cast<xi::SkillType>(PSkill->getType());
        return type == xi::SkillType::Archery || type == xi::SkillType::Marksmanship || type == xi::SkillType::Throwing;
    };

    if (isRangedType(PWeaponSkill) || distance(POwner->loc.p, target->loc.p) <= 3.0f + POwner->modelHitboxSize + target->modelHitboxSize)
    {
        return true;
    }

    const bool listHasRanged = std::ranges::any_of(tp_skills, [&](const TrustSkill_t& other)
    {
        const CWeaponSkill* POther = other.skill_type == G_REACTION::WS ? battleutils::GetWeaponSkill(other.skill_id) : nullptr;
        return POther != nullptr && isRangedType(POther);
    });

    return !listHasRanged;
}

// the opening pick (the engine's HIGHEST without a skillchain: the last weapon skill of the list), skipping area weapon
// skills that AreaWeaponSkillOk holds back; none (the mate keeps its TP) when every one is an area weapon skill
auto CGambitsContainer::OpeningWeaponSkill(const CBattleEntity* target) const -> Maybe<TrustSkill_t>
{
    for (auto it = tp_skills.rbegin(); it != tp_skills.rend(); ++it)
    {
        if (AreaWeaponSkillOk(*it, target))
        {
            return *it;
        }
    }

    return std::nullopt;
}

// XI: Forever Offline (2026-12-24) the weapon skill a rule names, when the member can use it now. The preferred list narrows "Best" only: one that is not on it is still found.
auto CGambitsContainer::NamedWeaponSkill(const uint32 id) const -> Maybe<TrustSkill_t>
{
    for (const auto* skills : { &tp_skills, &usable_skills })
    {
        for (const auto& skill : *skills)
        {
            if (skill.skill_type == G_REACTION::WS && skill.skill_id == id)
            {
                return skill;
            }
        }
    }

    return std::nullopt;
}

// Does one of this member's weapon skills form a skillchain with these properties? `only` = that weapon skill alone (a rule that
// names it); 0 = any that the closing choice may take (TryRuleWeaponSkill), so not an area one that is never chosen by itself.
auto CGambitsContainer::ClosesWith(const std::list<xi::SkillchainType>& resonance, const CBattleEntity* target, const uint32 only) const -> bool
{
    if (only != 0)
    {
        const auto named = NamedWeaponSkill(only);
        return named && battleutils::FormSkillchain(resonance, propertiesOf(*named)) != xi::SkillchainType::None;
    }

    const bool byRules = WeaponSkillsByRules(); // (a rule uses weapon skills only, no monster-style skill of a Trust)
    return std::ranges::any_of(tp_skills, [&](const TrustSkill_t& skill)
                               {
                                   if (byRules && skill.skill_type != G_REACTION::WS)
                                   {
                                       return false;
                                   }

                                   if (!AreaWeaponSkillOk(skill, target))
                                   {
                                       return false;
                                   }

                                   return battleutils::FormSkillchain(resonance, propertiesOf(skill)) != xi::SkillchainType::None;
                               });
}

// XI: Forever Offline (beta polish): the range test CTrustEntity::OnWeaponSkillFinished applies after the TP is spent, used
// before the weapon skill starts so an out-of-range attempt keeps the TP instead of wasting it.
auto CGambitsContainer::InWeaponSkillRange(const CWeaponSkill* PWeaponSkill, const CBattleEntity* target) const -> bool
{
    if (PWeaponSkill == nullptr || target == nullptr)
    {
        return false;
    }

    return distance(POwner->loc.p, target->loc.p) <= PWeaponSkill->getRange() + target->modelHitboxSize + POwner->modelHitboxSize;
}

// XI: Forever Offline (2026-12-13, Discord Jaymz: a Bard at mid range counted as a skillchain partner): can this member hit the
// enemy with one of its weapon skills from where it stands? A bow or gun reaches from afar, a melee weapon does not.
// Many Trusts have only monster-style skills (G_REACTION::MS): those count by their own distance.
// `only` = the one a rule names; 0 = any it chooses among.
auto CGambitsContainer::ReachesWithWeaponSkill(const CBattleEntity* target, const uint32 only) const -> bool
{
    if (only != 0)
    {
        const auto named = NamedWeaponSkill(only);
        return named && InWeaponSkillRange(battleutils::GetWeaponSkill(named->skill_id), target);
    }

    return std::ranges::any_of(tp_skills, [&](const TrustSkill_t& skill)
    {
        if (skill.skill_type == G_REACTION::MS)
        {
            const auto* PMobSkill = battleutils::GetMobSkill(static_cast<xi::MobSkill>(skill.skill_id));
            return PMobSkill != nullptr && target != nullptr &&
                   distance(POwner->loc.p, target->loc.p) <= PMobSkill->getDistance() + target->modelHitboxSize + POwner->modelHitboxSize;
        }

        return skill.skill_type == G_REACTION::WS && InWeaponSkillRange(battleutils::GetWeaponSkill(skill.skill_id), target);
    });
}

// XI: Forever Offline (Gambits weapon skill settings): is another party member ready to follow an opening weapon skill?
// Alive, in the same zone, within 20 yalms of the enemy, with at least 1000 TP, and - for a Trust or squad mate - with
// a weapon skill that reaches the enemy and a TP setting that closes (not an opener: OPENER / OPEN_AT_TP; AT_TP only once its own threshold is
// reached). Its weapon skill must also form a skillchain with the one this member opens with: `opener`, or 0 = the opening
// pick. Players (and bots) count when they have the TP: they choose their own weapon skills.
auto CGambitsContainer::PotentialCloserReady(const CBattleEntity* target, const uint32 opener) const -> bool
{
    auto* PMaster = Master();
    if (PMaster == nullptr || target == nullptr)
    {
        return false;
    }

    Maybe<TrustSkill_t> opening = std::nullopt;
    if (opener == 0)
    {
        opening = OpeningWeaponSkill(target);
    }
    else
    {
        opening = NamedWeaponSkill(opener);
    }

    if (!opening)
    {
        return false; // (this member has nothing to open with)
    }

    const std::list<xi::SkillchainType> resonance = propertiesOf(*opening);

    bool ready = false;
    // XI: Forever Offline (alliances, 2026-12-13): any member of the alliance can close (design 6.1), not only the own party
    // clang-format off
    ForOwnAlliance([&](CBattleEntity* PMember)
    {
        if (ready || PMember == nullptr || PMember == POwner || !PMember->isAlive() || PMember->loc.zone != POwner->loc.zone ||
            PMember->health.tp < 1000 || distance(PMember->loc.p, target->loc.p) > 20.0f)
        {
            return;
        }

        // (unified gambits) a trust, or a character the engine runs: its weapon skill settings say whether it closes
        if (PMember->objtype == TYPE_TRUST || ContainerOf(PMember) != nullptr)
        {
            const auto* POther = ContainerOf(PMember);
            if (POther == nullptr)
            {
                return;
            }

            const auto& other = *POther;
            // (Gambits-only plan, phase 2b) a member whose rules hold weapon skill rows closes by its rules: with the TP and a
            // weapon skill it counts, whatever its old trigger says
            // (weapon skills only by rules) a member with a Rule Set and no weapon skill row uses none, so it closes nothing
            if (other.WeaponSkillsByRules())
            {
                // (2026-12-08, the owner) and only with a row that closes ("a skillchain is open"): a member that uses its
                // weapon skill by itself is not a partner
                ready = other.HasClosingWeaponSkillRule() &&
                        std::ranges::any_of(other.gambits, [&](const Gambit_t& gambit)
                        {
                            const uint32 named = ruleWeaponSkill(gambit);
                            return ruleAsksToClose(gambit) && other.ReachesWithWeaponSkill(target, named) && other.ClosesWith(resonance, target, named);
                        });
                return;
            }

            if (other.tp_skills.empty() || other.tp_trigger == G_TP_TRIGGER::OPENER || other.tp_trigger == G_TP_TRIGGER::OPEN_AT_TP)
            {
                return;
            }

            if ((other.tp_trigger == G_TP_TRIGGER::AT_TP || other.tp_trigger == G_TP_TRIGGER::RANDOM) && PMember->health.tp < other.tp_value)
            {
                return;
            }

            if (!other.ReachesWithWeaponSkill(target) || !other.ClosesWith(resonance, target, 0))
            {
                return;
            }
        }

        ready = true;
    });
    // clang-format on

    return ready;
}

// XI: Forever Offline (Gambits weapon skill settings): OPEN_AT_TP, CLOSE_ONLY, OPEN_CLOSE_AT_TP and AT_TP.
// "Window" = the engine's closing window (a skillchain effect older than 3 s, tier 0), the same test as CLOSER.
// Selection is the engine's HIGHEST: the closer that forms the best skillchain when the target has a skillchain effect,
// otherwise the last weapon skill of the list (the opening pick). tp_skills is already only the chosen weapon skill when
// the player chose one that the mate can use (squad.cpp limitWeaponSkills).
auto CGambitsContainer::TrySettingsTrustSkill(CBattleEntity* target, const bool dryRun) -> bool
{
    if (tp_skills.empty())
    {
        return false;
    }

    const auto  tp        = POwner->health.tp;
    const bool  forced    = tp >= 3000; // the engine's release: never hold TP at 3000
    const auto  threshold = std::clamp<uint16>(tp_value, 1000, 3000);
    auto*       PSCEffect = target->StatusEffectContainer->GetStatusEffect(xi::StatusEffect::Skillchain);
    const bool  window    = PSCEffect != nullptr && PSCEffect->GetStartTime() + 3s < timer::now() && PSCEffect->GetTier() == 0;
    const auto  canOpen   = [&]()
    {
        return PSCEffect == nullptr && tp >= threshold && PotentialCloserReady(target, 0);
    };

    bool fire          = false;
    bool allowFallback = false; // may use the opening pick when nothing closes
    switch (tp_trigger)
    {
        case G_TP_TRIGGER::OPEN_AT_TP:
            fire          = forced || canOpen();
            allowFallback = true;
            break;
        case G_TP_TRIGGER::CLOSE_ONLY:
            fire          = forced || window;
            allowFallback = forced;
            break;
        case G_TP_TRIGGER::OPEN_CLOSE_AT_TP:
            if (window)
            {
                fire          = true;
                allowFallback = forced;
            }
            else
            {
                fire          = forced || canOpen();
                allowFallback = true;
            }
            break;
        case G_TP_TRIGGER::AT_TP:
            fire          = forced || tp >= threshold;
            allowFallback = true;
            break;
        default:
            break;
    }

    if (!fire)
    {
        return false;
    }

    Maybe<TrustSkill_t> chosen_skill;
    if (PSCEffect != nullptr)
    {
        // XI: Forever Offline (job expansion): one type once a chain formed (Darkness II = 16 no longer splits)
        std::list<xi::SkillchainType> resonanceProperties = resonanceOf(PSCEffect);

        xi::SkillchainType chosen_skillchain = xi::SkillchainType::None;
        for (const auto& skill : tp_skills)
        {
            std::list<xi::SkillchainType> skillProperties;
            skillProperties.emplace_back((xi::SkillchainType)skill.primary);
            skillProperties.emplace_back((xi::SkillchainType)skill.secondary);
            skillProperties.emplace_back((xi::SkillchainType)skill.tertiary);
            if (xi::SkillchainType possible_skillchain = battleutils::FormSkillchain(resonanceProperties, skillProperties);
                possible_skillchain != xi::SkillchainType::None && possible_skillchain >= chosen_skillchain &&
                AreaWeaponSkillOk(skill, target)) // (2026-12-05: not an area one on a lone monster)
            {
                chosen_skill      = skill;
                chosen_skillchain = possible_skillchain;
            }
        }
    }

    if (!chosen_skill && allowFallback)
    {
        chosen_skill = OpeningWeaponSkill(target); // (2026-12-05) the last allowed one (was tp_skills.back())
    }

    if (!chosen_skill || chosen_skill->skill_type != G_REACTION::WS)
    {
        return false;
    }

    CWeaponSkill* PWeaponSkill = battleutils::GetWeaponSkill(chosen_skill->skill_id);
    if (PWeaponSkill == nullptr)
    {
        return false;
    }

    auto* wsTarget = (chosen_skill->valid_targets & xi::TargetType::Self) != xi::TargetType::None ? static_cast<CBattleEntity*>(POwner) : target;
    if (wsTarget != POwner && !InWeaponSkillRange(PWeaponSkill, wsTarget))
    {
        return false; // too far: keep the TP and try again next tick (also at 3000 TP)
    }

    if (wsTarget != POwner && SkillchainTooFresh(wsTarget))
    {
        return false; // (2026-12-09) lands 3 s after the last one at the earliest, or it would not chain
    }

    if (wsTarget != POwner && WeaponSkillHeld(PWeaponSkill, wsTarget))
    {
        return false; // (alliances: a hold call, sleep safety; the TP is kept)
    }

    if (dryRun)
    {
        return true;
    }

    auto* controller = m_Host.get();
    return controller->WeaponSkill(wsTarget->entityId(), PWeaponSkill->getID());
}

// XI: Forever Offline (Gambits-only plan, phase 2b): do the rules hold a weapon skill row?
auto CGambitsContainer::HasWeaponSkillRules() const -> bool
{
    return (WsRuleFlags() & 1) != 0;
}

// (2026-12-08, audit P2) see the header: one walk through the rules per change of the list
auto CGambitsContainer::WsRuleFlags() const -> int8
{
    if (m_wsRuleFlags >= 0)
    {
        return m_wsRuleFlags;
    }

    int8 flags = 0;
    for (const auto& gambit : gambits)
    {
        for (const auto& action : gambit.actions)
        {
            if (action.reaction == G_REACTION::WS)
            {
                flags |= 1;
            }
        }

        if (ruleAsksToClose(gambit))
        {
            flags |= 2;
        }
    }

    m_wsRuleFlags = flags;
    return flags;
}

// XI: Forever Offline (2026-12-08, the owner): do the rules hold a weapon skill row that closes a skillchain - one with the
// condition "a skillchain is open" (SC_AVAILABLE, on any subject)? A member whose weapon skill rows only say "TP >= 1000"
// (it uses its weapon skill by itself) is nobody's partner: its TP no longer makes another member open.
auto CGambitsContainer::HasClosingWeaponSkillRule() const -> bool
{
    return (WsRuleFlags() & 2) != 0;
}

// XI: Forever Offline (owner, 2026-12-07: weapon skills only by rules)
auto CGambitsContainer::WeaponSkillsByRules() const -> bool
{
    return HasWeaponSkillRules() || POwner->GetLocalVar("SQUAD_WS_BYRULES") != 0;
}

// XI: Forever Offline (Gambits-only plan, phase 2b): a weapon skill as a Rule Set row. The rule's conditions decided when
// (its TP, a skillchain to close, a partner ready to close an opening); this only picks the weapon skill and uses it:
//   SPECIFIC with a weapon skill id: that one, when the member has it now;
//   otherwise the engine's HIGHEST, as the weapon skill settings pick (TrySettingsTrustSkill): the closer that forms the
//   best skillchain when the enemy has a skillchain effect, else the opening pick.
// A squad Thief preparing Sneak / Trick Attack keeps its TP for a moment (HoldWeaponSkill), as on the automatic path.
// XI: Forever Offline (Squadmates V2, 2026-12-12): the ammunition a ranged attack rule names (an item id; 0 = the usual one).
// Asks modules/custom/v2/ammo.lua (listener SQUAD_AMMO_REQUEST), which puts it on and answers in SQUAD_AMMO_READY at once
// (1 = it is on). False: not now (none to use, or the character is busy: the ammunition is never changed during a shot).
auto CGambitsContainer::RequestRuleAmmo(const uint32 itemId) -> bool
{
    // (nothing named and nothing special on: nothing to do)
    if (POwner->objtype != TYPE_PC || (itemId == 0 && POwner->GetLocalVar("SQUAD_AMMO_ON") == 0))
    {
        return true;
    }

    if (!POwner->PAI->CanChangeState())
    {
        return false;
    }

    POwner->SetLocalVar("SQUAD_AMMO_READY", 0);
    POwner->PAI->EventHandler.triggerListener("SQUAD_AMMO_REQUEST", POwner, itemId);
    return itemId == 0 || POwner->GetLocalVar("SQUAD_AMMO_READY") != 0;
}

auto CGambitsContainer::TryRuleWeaponSkill(const Action_t& action, const bool dryRun, const bool ignoreHold) -> bool
{
    auto* target = POwner->GetBattleTarget();
    if (target == nullptr || tp_skills.empty() || POwner->health.tp < 1000 || (!ignoreHold && HoldWeaponSkill(target)))
    {
        return false;
    }

    const auto traceNamed = [&](const char* reason)
    {
        if (!dryRun && action.select == G_SELECT::SPECIFIC && action.select_arg != 0)
        {
            TraceRefusal(POwner, "ws", action.select_arg, target->entityId(), reason);
        }
    };

    Maybe<TrustSkill_t> chosen_skill;
    if (action.select == G_SELECT::SPECIFIC && action.select_arg != 0)
    {
        chosen_skill = NamedWeaponSkill(action.select_arg);
    }
    else
    {
        if (auto* PSCEffect = target->StatusEffectContainer->GetStatusEffect(xi::StatusEffect::Skillchain); PSCEffect != nullptr)
        {
            std::list<xi::SkillchainType> resonanceProperties = resonanceOf(PSCEffect);
            xi::SkillchainType            chosen_skillchain   = xi::SkillchainType::None;
            for (const auto& skill : tp_skills)
            {
                std::list<xi::SkillchainType> skillProperties;
                skillProperties.emplace_back((xi::SkillchainType)skill.primary);
                skillProperties.emplace_back((xi::SkillchainType)skill.secondary);
                skillProperties.emplace_back((xi::SkillchainType)skill.tertiary);
                if (xi::SkillchainType possible_skillchain = battleutils::FormSkillchain(resonanceProperties, skillProperties);
                    possible_skillchain != xi::SkillchainType::None && possible_skillchain >= chosen_skillchain &&
                    AreaWeaponSkillOk(skill, target))
                {
                    chosen_skill      = skill;
                    chosen_skillchain = possible_skillchain;
                }
            }
        }

        if (!chosen_skill)
        {
            chosen_skill = OpeningWeaponSkill(target);
        }
    }

    if (!chosen_skill || chosen_skill->skill_type != G_REACTION::WS)
    {
        traceNamed("not among usable weapon skills");
        return false;
    }

    CWeaponSkill* PWeaponSkill = battleutils::GetWeaponSkill(chosen_skill->skill_id);
    if (PWeaponSkill == nullptr)
    {
        traceNamed("weapon skill data unavailable");
        return false;
    }

    auto* wsTarget = (chosen_skill->valid_targets & xi::TargetType::Self) != xi::TargetType::None ? static_cast<CBattleEntity*>(POwner) : target;
    if (wsTarget != POwner && !InWeaponSkillRange(PWeaponSkill, wsTarget))
    {
        traceNamed("outside weapon skill range");
        return false; // too far: keep the TP, the rule tries again on the next pass
    }

    if (wsTarget != POwner && SkillchainTooFresh(wsTarget))
    {
        traceNamed("skillchain window too early");
        return false; // (2026-12-09) lands 3 s after the last one at the earliest, or it would not chain
    }

    if (wsTarget != POwner && WeaponSkillHeld(PWeaponSkill, wsTarget))
    {
        traceNamed("held by weapon skill policy");
        return false; // (alliances: a hold call, sleep safety; the TP is kept)
    }

    if (dryRun)
    {
        return true;
    }

    return m_Host->WeaponSkill(wsTarget->entityId(), PWeaponSkill->getID());
}

// XI: Forever Offline (2026-12-08, "Refresh early"): see gambits_container.h
auto CGambitsContainer::RefreshEarlyWindow(const Gambit_t& gambit) -> std::optional<timer::duration>
{
    bool marked = false;
    for (const auto& group : gambit.predicate_groups)
    {
        for (const auto& predicate : group.predicates)
        {
            marked = marked || squad::condsubject::BaseOf(static_cast<uint16_t>(predicate.condition)) == static_cast<uint16_t>(G_CONDITION::REFRESH_EARLY);
        }
    }

    if (!marked)
    {
        return std::nullopt;
    }

    timer::duration cast = timer::duration::zero();
    if (!gambit.actions.empty() && gambit.actions.front().reaction == G_REACTION::MA)
    {
        const auto&    action  = gambit.actions.front();
        Maybe<xi::Spell> spellId = std::nullopt;
        if (action.select == G_SELECT::SPECIFIC)
        {
            spellId = static_cast<xi::Spell>(action.select_arg);
        }
        else if (action.select == G_SELECT::HIGHEST && Spells() != nullptr)
        {
            spellId = Spells()->GetBestAvailable(static_cast<xi::SpellFamily>(action.select_arg));
        }

        if (spellId.has_value())
        {
            if (const auto* PSpell = spell::GetSpell(spellId.value()); PSpell != nullptr)
            {
                cast = PSpell->getCastTime();
            }
        }
    }

    return cast + 2s;
}

// XI: Forever Offline (owner, 2026-12-07): do the conditions of this rule hold now, for its own target? Self rules read the
// member, Enemy rules its battle target; rules for other targets are not judged here (false).
auto CGambitsContainer::GambitConditionsHold(Gambit_t& gambit) -> bool
{
    CBattleEntity* PTrigger = nullptr;
    if (gambit.target_selector == G_TARGET::SELF || gambit.target_selector == G_TARGET::TRIGGER_SELF_ACTION_TARGET)
    {
        PTrigger = POwner;
    }
    else if (gambit.target_selector == G_TARGET::TARGET)
    {
        PTrigger = POwner->GetBattleTarget();
    }

    if (PTrigger == nullptr || PTrigger->isDead())
    {
        return false;
    }

    bool all = true;
    for (size_t groupIndex = 0; groupIndex < gambit.predicate_groups.size() && all; ++groupIndex)
    {
        all = CheckTrigger(PTrigger, gambit, groupIndex, gambit.predicate_groups[groupIndex]);
    }

    return all;
}

// XI: Forever Offline (owner, 2026-12-07): the weapon skill rules in their order, outside the rules pass - for the squad
// SA/TA pairing (would the weapon skill go now? use it right after Sneak / Trick Attack). The weapon skill hold itself is
// not asked again here (it is what asks).
auto CGambitsContainer::RuleWeaponSkillNow(const bool fire) -> bool
{
    const auto now     = timer::now();
    const auto tactics = POwner->GetLocalVar(squad::alliance::VarTactics);
    for (auto& gambit : gambits)
    {
        // (alliances) a rule out of play by its tactics gate is not looked at here either
        if (gambit.actions.empty() || gambit.actions.front().reaction != G_REACTION::WS ||
            now < gambit.last_used + std::chrono::seconds(gambit.retry_delay) ||
            !squad::alliance::InPlay(gambit.tactics_in, gambit.tactics_not, tactics) || !GambitConditionsHold(gambit))
        {
            continue;
        }

        const GearSetScope gearSetScope(fire ? static_cast<CBattleEntity*>(POwner) : nullptr, gambit.gear_set); // (gear swaps: this rule's set)
        if (TryRuleWeaponSkill(gambit.actions.front(), !fire, true))
        {
            if (fire)
            {
                gambit.last_used = now;
                const auto* PTarget = POwner->GetBattleTarget();
                if (gambit.target_selector == G_TARGET::TARGET)
                {
                    StartTimer(gambit, PTarget);
                }
                else
                {
                    StartTimer(gambit, POwner);
                }

                gambit.NoteUsed(now, PTarget != nullptr ? PTarget->getName() : "");
            }

            return true;
        }
    }

    return false;
}

// XI: Forever Offline (owner, 2026-12-07): a rule that uses this job ability could act now by its conditions
auto CGambitsContainer::AbilityRuleHolds(const uint16 abilityId) -> bool
{
    for (auto& gambit : gambits)
    {
        if (gambit.actions.empty())
        {
            continue;
        }

        const auto& action = gambit.actions.front();
        if (action.reaction == G_REACTION::JA && action.select == G_SELECT::SPECIFIC && action.select_arg == abilityId && GambitConditionsHold(gambit))
        {
            return true;
        }
    }

    return false;
}

// XI: Forever Offline (2026-11-23, gambits_sata.h): would the weapon skill go now if it were not held for Sneak/Trick
// Attack? The real path in dry-run mode, so the two can never disagree. Needs 1000 TP, as Tick asks before it tries.
auto CGambitsContainer::WeaponSkillWouldFire() -> bool
{
    // (owner, 2026-12-07) weapon skills by rules: the weapon skill rules say whether one would go now
    if (WeaponSkillsByRules())
    {
        return POwner->health.tp >= 1000 && RuleWeaponSkillNow(false);
    }

    return POwner->health.tp >= 1000 && TryTrustSkill(true);
}

// XI: Forever Offline (2026-12-04, Discord Jaymz, squad_tp_rule.h): could a rule that reads the mate's own TP act now?
// Its conditions hold for its target, it is not resting after its last use, and its first action is a job ability the
// mate has and that is off recast (Berserk, Boost, Sneak Attack ...). Then Tick holds the weapon skill for this pass.
auto CGambitsContainer::TpRuleReady(const timer::time_point tick) -> bool
{
    namespace cs = squad::condsubject;
    namespace tr = squad::tprule;

    for (auto& gambit : gambits)
    {
        if (gambit.actions.empty() || tick < gambit.last_used + std::chrono::seconds(gambit.retry_delay))
        {
            continue;
        }

        const bool ruleOnSelf = gambit.target_selector == G_TARGET::SELF || gambit.target_selector == G_TARGET::TRIGGER_SELF_ACTION_TARGET;
        bool       readsTp    = false;
        for (const auto& group : gambit.predicate_groups)
        {
            for (const auto& predicate : group.predicates)
            {
                const auto raw        = static_cast<uint16_t>(predicate.condition);
                const bool hasSubject = raw >= cs::SubjectStep;
                const auto base       = hasSubject ? static_cast<G_CONDITION>(cs::BaseOf(raw)) : predicate.condition;
                const bool tpCond     = base == G_CONDITION::TP_GTE || base == G_CONDITION::TP_LT;
                readsTp               = readsTp || tr::ReadsOwnTp(tpCond, hasSubject, hasSubject && !cs::UnknownSubject(raw) && cs::SubjectOf(raw) == cs::Subject::Self, ruleOnSelf);
            }
        }
        if (!readsTp)
        {
            continue;
        }

        // the trigger target: the mate itself, or its enemy (other targets: not checked here, the weapon skill goes first)
        CBattleEntity* PTrigger = nullptr;
        if (ruleOnSelf)
        {
            PTrigger = POwner;
        }
        else if (gambit.target_selector == G_TARGET::TARGET)
        {
            PTrigger = POwner->GetBattleTarget();
        }
        if (PTrigger == nullptr || PTrigger->isDead())
        {
            continue;
        }

        const auto& action = gambit.actions.front();
        if (action.reaction != G_REACTION::JA || action.select != G_SELECT::SPECIFIC)
        {
            continue;
        }
        const auto id = static_cast<xi::JobAbility>(action.select_arg);
        if (ability::GetAbility(id) == nullptr || !ability::CanLearnAbility(POwner, std::to_underlying(id)) ||
            m_Host->HasAbilityRecast(std::to_underlying(id)))
        {
            continue;
        }

        bool all = true;
        for (size_t groupIndex = 0; groupIndex < gambit.predicate_groups.size() && all; ++groupIndex)
        {
            all = CheckTrigger(PTrigger, gambit, groupIndex, gambit.predicate_groups[groupIndex]);
        }
        if (all)
        {
            return true;
        }
    }

    return false;
}

// XI: Forever Offline (2026-11-23, option B, gambits_sata.h): an opening on the target that this mate is set to close -
// its weapon skill settings close (Close, Open + Close, the engine's CLOSER / CLOSER_UNTIL_TP) and one of its weapon skills
// forms a skillchain with the opening, the test the real closing choice makes. Returns the milliseconds since the opening
// landed and the opening's duration, or nothing. Any opener counts (a member, a player, a trust).
auto CGambitsContainer::CloserOpening(const CBattleEntity* target) -> std::optional<std::pair<int64, int64>>
{
    if (target == nullptr || tp_skills.empty())
    {
        return std::nullopt;
    }

    // (2026-12-14, Discord Jaymz) weapon skills by rules: those settings are not used, the rules say whether it closes (below)
    const bool byRules = WeaponSkillsByRules();
    if (byRules ? POwner->GetLocalVar("SQUAD_SATA_WSHOLD") == 0
                : (tp_trigger != G_TP_TRIGGER::CLOSE_ONLY && tp_trigger != G_TP_TRIGGER::OPEN_CLOSE_AT_TP && tp_trigger != G_TP_TRIGGER::CLOSER &&
                   tp_trigger != G_TP_TRIGGER::CLOSER_UNTIL_TP))
    {
        return std::nullopt;
    }

    auto* PSCEffect = target->StatusEffectContainer->GetStatusEffect(xi::StatusEffect::Skillchain);
    if (PSCEffect == nullptr || PSCEffect->GetTier() != 0)
    {
        return std::nullopt;
    }

    const std::list<xi::SkillchainType> resonance = resonanceOf(PSCEffect);
    // (by rules: RuleCloses looks at what each rule uses, which may be one outside the preferred list)
    const bool closes = byRules || std::ranges::any_of(tp_skills, [&](const TrustSkill_t& skill)
                                            {
                                                const std::list<xi::SkillchainType> properties = { static_cast<xi::SkillchainType>(skill.primary),
                                                                                                   static_cast<xi::SkillchainType>(skill.secondary),
                                                                                                   static_cast<xi::SkillchainType>(skill.tertiary) };
                                                return skill.skill_type == G_REACTION::WS &&
                                                       battleutils::FormSkillchain(resonance, properties) != xi::SkillchainType::None;
                                            });
    if (!closes || (byRules && !RuleCloses(resonance, PSCEffect->GetStartTime() + 3s < timer::now())))
    {
        return std::nullopt;
    }

    const auto since    = std::chrono::duration_cast<std::chrono::milliseconds>(timer::now() - PSCEffect->GetStartTime()).count();
    const auto duration = std::chrono::duration_cast<std::chrono::milliseconds>(PSCEffect->GetDuration()).count();
    return std::make_pair(static_cast<int64>(since), static_cast<int64>(duration));
}

// XI: Forever Offline (2026-12-14, Discord Jaymz): weapon skills by rules - would the rules close this opening? The first weapon
// skill rule whose conditions hold is the one that goes: does its weapon skill form a skillchain? (A rule for one weapon skill
// that does not chain keeps its Sneak Attack as before.) Before the window opens no "Skillchain: open" rule holds yet: then any
// weapon skill rule that closes it counts, so the ability can be made ready in time.
auto CGambitsContainer::RuleCloses(const std::list<xi::SkillchainType>& resonance, const bool windowOpen) -> bool
{
    const auto now   = timer::now();
    bool       later = false;
    for (auto& gambit : gambits)
    {
        if (gambit.actions.empty() || gambit.actions.front().reaction != G_REACTION::WS ||
            now < gambit.last_used + std::chrono::seconds(gambit.retry_delay))
        {
            continue;
        }

        const auto forms = [&](const TrustSkill_t& skill)
        {
            return skill.skill_type == G_REACTION::WS && battleutils::FormSkillchain(resonance, propertiesOf(skill)) != xi::SkillchainType::None;
        };

        bool closes = false;
        if (const uint32 only = ruleWeaponSkill(gambit); only != 0)
        {
            const auto named = NamedWeaponSkill(only);
            closes           = named && forms(*named);
        }
        else
        {
            closes = std::ranges::any_of(tp_skills, forms);
        }

        if (GambitConditionsHold(gambit))
        {
            return closes;
        }

        later = later || closes;
    }

    return later && !windowOpen;
}

// XI: Forever Offline (2026-12-14, Discord Jaymz, gambits_sata.h RuleClosePassDue): the rules of a thief that pairs Sneak / Trick
// Attack with its weapon skill run at once when a window opens that they close, and every RuleHoldPassMs while the close waits
auto CGambitsContainer::SataClosePassDue(const bool busy) -> bool
{
    if (busy || POwner->GetLocalVar("SQUAD_SATA_WSHOLD") == 0 || POwner->health.tp < 1000 || !WeaponSkillsByRules())
    {
        return false;
    }

    const auto now = timer::now();
    if (m_sataHeldPassAt != timer::time_point{} && now >= m_sataHeldPassAt)
    {
        m_sataHeldPassAt = timer::time_point{};
        return true;
    }

    const auto* target = POwner->GetBattleTarget();
    const auto  start  = SataOpeningStart(target);
    if (!start.has_value() || *start == m_sataPassOpening || *start + 3s >= now)
    {
        return false;
    }

    const auto opening = CloserOpening(target);
    if (!opening.has_value() || !sata::RuleClosePassDue(true, false, static_cast<uint16>(POwner->health.tp), opening->first, opening->second))
    {
        return false;
    }

    m_sataPassOpening = *start;
    return true;
}

// XI: Forever Offline (2026-12-03, Discord Y'shtola: after each zone a /WHM mate and the WHM both cast Protect / Shell, the
// sub job's lower tier first): true when another squad mate of the party, alive and within 20 yalms, can cast a higher tier of
// spellId's area buff (Protectra or Shellra; the tiers of a family have rising spell ids) right now. Any other spell: false.
auto CGambitsContainer::HigherAreaBuffElsewhere(const xi::Spell spellId) const -> bool
{
    auto* PSpell  = spell::GetSpell(spellId);
    auto* PMaster = Master();
    if (PSpell == nullptr || PMaster == nullptr)
    {
        return false;
    }

    const xi::SpellFamily family = PSpell->getSpellFamily();
    if (family != xi::SpellFamily::Protectra && family != xi::SpellFamily::Shellra)
    {
        return false;
    }

    // XI: Forever Offline (Squadmates V2, 2026-12-11, Gambits on bot bodies F) every member the engine runs counts: a squad
    // mate (a trust with SQUAD_ID) and a character (a squad mate's body, an invited bot: its container's spells, the ones it
    // learned and may cast). Before, only the player's trusts were looked at, so a body and a mate both cast their area buff.
    bool higher = false;
    // clang-format off
    ForOwnParty([&](CBattleEntity* PMember) // (alliances: Protectra and Shellra are for the owner's own party)
    {
        if (higher || PMember == nullptr || PMember == POwner || !PMember->isAlive() || PMember->loc.zone != POwner->loc.zone ||
            distance(PMember->loc.p, POwner->loc.p) > 20.0f)
        {
            return;
        }

        if (PMember->objtype == TYPE_TRUST && PMember->GetLocalVar("SQUAD_ID") == 0)
        {
            return; // (a trust that is not a squad mate)
        }

        const auto* POther = ContainerOf(PMember);
        auto*       PSpells = POther != nullptr ? POther->Spells() : nullptr;
        if (PSpells == nullptr)
        {
            return;
        }

        // (2026-12-26) and it has a rule that casts it: one that only knows the spell never would
        const bool casts = std::ranges::any_of(POther->gambits, [&](const Gambit_t& other)
        {
            if (other.actions.empty())
            {
                return false;
            }

            // ("Keep buffs up" with Protectra / Shellra ticked: squad_smart.lua S.BUFFS; they are cast by a rule for itself only)
            const auto& first = other.actions.front();
            const auto  kind  = PickKind(first.select_arg);
            if (first.reaction == G_REACTION::MA && first.select == G_SELECT::SQUAD_PICK && (kind == PickKindBuffs || kind == PickKindBuffsEarly))
            {
                const uint32 tick = family == xi::SpellFamily::Protectra ? 32 : 64;
                return (first.select_arg & tick) != 0 &&
                       (other.target_selector == G_TARGET::SELF || other.target_selector == G_TARGET::TRIGGER_TARGET_ACTION_SELF);
            }

            CSpell* PRule = RuleSpellSample(first);
            return PRule != nullptr && PRule->getSpellFamily() == family;
        });
        if (!casts)
        {
            return;
        }

        if (const auto best = PSpells->GetBestAvailable(family);
            best.has_value() && static_cast<uint16>(best.value()) > static_cast<uint16>(spellId))
        {
            higher = true;
        }
    });
    // clang-format on

    return higher;
}

// true: the area buff is left to that mate now. For 20 seconds at most, so nobody goes without when it does not get to it
auto CGambitsContainer::LeaveAreaBuff(const xi::Spell spellId, const timer::time_point tick) -> bool
{
    if (!HigherAreaBuffElsewhere(spellId))
    {
        return false;
    }

    if (tick - m_areaBuffLeftAt > 60s)
    {
        m_areaBuffLeftAt = tick;
    }

    return tick - m_areaBuffLeftAt < 20s;
}

// currently only used for Uka Totlihn to determin what samba to use.
auto CGambitsContainer::PartyHasHealer() -> bool
{
    bool hasHealer = false;
    // clang-format off
        ForOwnParty([&](CBattleEntity* PMember)
        {
            auto jobType = PMember->GetMJob();

            if (jobType == xi::Job::WHM || jobType == xi::Job::RDM || jobType == xi::Job::PLD || jobType == xi::Job::SCH)
            {
                hasHealer = true;
            }
        });
    // clang-format on
    return hasHealer;
}

// used to check for tanks in party (Volker, AA Hume)
auto CGambitsContainer::PartyHasTank() -> bool
{
    bool hasTank = false;
    // clang-format off
        ForOwnParty([&](CBattleEntity* PMember)
        {
            auto       jobType = PMember->GetMJob();
            const auto role    = squadRole(PMember); // XI: Forever Offline (job expansion): an explicit squad party role decides

            // (2026-12-01) a role set for the member decides (Tank among them); by job: PLD, RUN and, as before, NIN
            // (2026-12-17) with plans the Tank role alone, as the target Tank: a Ninja counts once it is ticked
            const bool byJob = (role == 0 || role == squad::partyrole::MultiBase) && !UsesPlans(POwner);
            if (InRole(PMember, squad::partyrole::Tank) || (byJob && jobType == xi::Job::NIN))
            {
                hasTank = true;
            }
        });
    // clang-format on
    return hasTank;
}

// XI: Forever Offline (job expansion): the cast time the mate would have for a spell, as battleutils::CalculateSpellCastTime
// computes it for the common cases (Fast Cast, Hasso/Seigan, the elemental/black magic cast-time modifier). Quick Magic
// and Arts are left out on purpose: the burst choice should rather leave a margin than count on a proc.
auto CGambitsContainer::EstimatedCastTime(CSpell* PSpell) const -> timer::duration
{
    if (PSpell == nullptr)
    {
        return 0s;
    }

    auto cast = std::chrono::duration_cast<std::chrono::milliseconds>(PSpell->getCastTime());
    if (POwner->StatusEffectContainer->HasStatusEffect({ xi::StatusEffect::Hasso, xi::StatusEffect::Seigan }))
    {
        cast = std::chrono::floor<std::chrono::milliseconds>(cast * 1.5);
    }

    if (PSpell->getSpellGroup() == xi::SpellGroup::Black)
    {
        cast = std::chrono::floor<std::chrono::milliseconds>(cast * (1.0f + POwner->getMod(xi::Mod::BLACK_MAGIC_CAST) / 100.0f));
    }

    const auto fastCast = std::clamp<int16>(POwner->getMod(xi::Mod::FASTCAST), 0, 50);
    cast                = std::chrono::floor<std::chrono::milliseconds>(cast * (1.0f - fastCast / 100.0f));
    return std::max<timer::duration>(cast, 0s);
}

// XI: Forever Offline (2026-11-29, Discord "best -ga against the weakness"): G_SELECT::BEST_AOE_WEAKNESS.
//  - the target's weakest element (lowest *_RES_RANK, as GetBestAgainstTargetWeakness), and its -ga family;
//  - the best spell of that family the mate can cast now (GetBestAvailable: known, MP, no recast);
//  - else the -ga the mate can cast with the highest MP cost (the highest tier) of any element;
//  - nothing (the rule waits) when the mate has no -ga: a single-target nuke is left to the rules below.
// Light and dark have no -ga: a target weakest to them gets the fallback.
auto CGambitsContainer::BestAoeAgainstWeakness(CBattleEntity* target) -> Maybe<xi::Spell>
{
    if (target == nullptr || Spells() == nullptr)
    {
        return std::nullopt;
    }

    // clang-format off
    const std::array<std::pair<xi::Mod, xi::SpellFamily>, 6> elements
    {{
        { xi::Mod::FIRE_RES_RANK,    xi::SpellFamily::Firaga   },
        { xi::Mod::ICE_RES_RANK,     xi::SpellFamily::Blizzaga },
        { xi::Mod::WIND_RES_RANK,    xi::SpellFamily::Aeroga   },
        { xi::Mod::EARTH_RES_RANK,   xi::SpellFamily::Stonega  },
        { xi::Mod::THUNDER_RES_RANK, xi::SpellFamily::Thundaga },
        { xi::Mod::WATER_RES_RANK,   xi::SpellFamily::Waterga  },
    }};
    // clang-format on

    // the weakest of all eight elements (light / dark included, so a target weakest to light does not pick fire for it)
    int16 weakest = std::min(target->getMod(xi::Mod::LIGHT_RES_RANK), target->getMod(xi::Mod::DARK_RES_RANK));
    for (const auto& [mod, family] : elements)
    {
        weakest = std::min(weakest, target->getMod(mod));
    }

    for (const auto& [mod, family] : elements)
    {
        if (target->getMod(mod) == weakest)
        {
            if (auto spell = Spells()->GetBestAvailable(family, target))
            {
                return spell;
            }
        }
    }

    Maybe<xi::Spell> choice   = std::nullopt;
    uint16         bestCost = 0;
    for (const auto& [mod, family] : elements)
    {
        if (const auto spell = Spells()->GetBestAvailable(family, target))
        {
            if (const CSpell* PSpell = spell::GetSpell(*spell); PSpell != nullptr && PSpell->getMPCost() > bestCost)
            {
                bestCost = PSpell->getMPCost();
                choice   = spell;
            }
        }
    }

    return choice;
}

// XI: Forever Offline (job expansion): the magic burst for G_SELECT::MB_ELEMENT.
//  - only a formed skillchain (tier > 0); its type is read whole (Darkness II), see resonanceOf;
//  - the burst elements of that type, each with its single-target nuke family (Light: Banish, then Holy; Dark: Drain);
//  - every spell of those families the mate has, with MP and no recast (GetAvailable);
//  - only spells whose cast (EstimatedCastTime) ends MagicBurstMargin before the skillchain effect runs out;
//  - of those: the element the target resists least (its *_RES_RANK), then the highest tier (the higher spell id),
//    then the shorter cast. A weaker spell that lands inside the window beats a stronger one that would not.
// Nothing (no cast) when no spell fits. Before, the best tier of the first burst element was cast whatever the window.
// XI: Forever Offline (F21, 2026-11-27): the adds an ENEMY_ADD rule may act on, nearest to this mate first (squad_add_target.h)
// (2026-11-29) allowAsleep: a slept add counts too (Provoke on the add the RDM put to sleep, hate ready when it wakes);
// ignoreHolds: another mate's hold on an add (it just cast on it) does not stop this rule (a tank's Provoke after the Sleep)
// XI: Forever Offline (2026-12-03, Discord Syfin; the owner: one rule for camp and roaming) true when this squad mate holds no
// camp, or PEntity stands inside its camp's fight reach (squad.lua sets SQUAD_CAMP and SQUAD_CAMP_X/Y/Z on the mate, encoded
// as value x 100 + 10000000; the reach is trust_controller.cpp's CampFightRadius, 20 yalms, plus the monster's hitbox)
auto CGambitsContainer::InCampOrRoaming(const CBattleEntity* PEntity) const -> bool
{
    if (PEntity == nullptr || !m_Host->SquadRules() || POwner->GetLocalVar("SQUAD_CAMP") == 0)
    {
        return true;
    }

    const auto decode = [](const uint32 v) { return (static_cast<float>(v) - 10000000.0f) / 100.0f; };
    position_t camp   = POwner->loc.p;
    camp.x            = decode(POwner->GetLocalVar("SQUAD_CAMP_X"));
    camp.z            = decode(POwner->GetLocalVar("SQUAD_CAMP_Z"));
    // (2026-12-12, Discord blitz) a character the engine runs: the player's Fight radius (bots.lua, every think). A Trust: 20.
    const uint32 own   = POwner->GetLocalVar("SQUAD_CAMP_FIGHT");
    const float  reach = (own >= 5 && own <= 60) ? static_cast<float>(own) : 20.0f; // (2026-12-17: 60, the Engage distance of a plan)
    return distance(camp, PEntity->loc.p, true) <= reach + PEntity->modelHitboxSize;
}

auto CGambitsContainer::AddsForRequest(CSpell* PSpell, const float reach) -> std::vector<CBattleEntity*>
{
    const bool sleepOnly = PutsToSleep(PSpell);
    auto       adds      = PickAdds(reach, false, false, sleepOnly, true);
    if (adds.empty())
    {
        adds = PickAdds(reach, false, true, sleepOnly, true);
    }

    return adds;
}

auto CGambitsContainer::PickAdds(const float reach, const bool allowAsleep, const bool ignoreHolds, const bool sleepOnly, const bool ignoreTries) -> std::vector<CBattleEntity*>
{
    namespace at = squad::addtarget;
    std::vector<CBattleEntity*> out;
    auto*                       PMaster = Master();
    if (PMaster == nullptr)
    {
        return out;
    }

    // the party's combat target: yours while you fight; else the one most squad mates fight (a camp you stand back from)
    CBattleEntity* PMain = PMaster->PAI->IsEngaged() ? PMaster->GetBattleTarget() : nullptr;
    // (2026-12-18, Discord Jaymz "add gambits run on any non-player target") your target is the fight only when it is one of
    // the party's foes: engaging the wrong monster during a pull made the real pull an "add", and the add rules ran on it.
    // A monster nobody of the party fights yet is not the fight: the squad's vote below decides, as when you stand back.
    if (PMain != nullptr)
    {
        const auto partyFoes = Foes(PMaster->loc.p, 50.0f);
        if (std::ranges::find(partyFoes, PMain) == partyFoes.end())
        {
            PMain = nullptr;
        }
    }

    if (PMain == nullptr)
    {
        HashMap<CBattleEntity*, int> votes;
        int                          best = 0;
        // XI: Forever Offline (Squadmates V2, 2026-12-11, Gambits on bot bodies F) the player's trusts and every character the
        // engine runs (a squad mate's body, an invited bot) vote; before, only the trusts did
        // clang-format off
        ForOwnParty([&](CBattleEntity* PMember) // (alliances: the owner's own party votes)
        {
            if (PMember == nullptr || PMember == PMaster || (PMember->objtype != TYPE_TRUST && ContainerOf(PMember) == nullptr) ||
                PMember->PAI == nullptr || !PMember->PAI->IsEngaged() || PMember->GetBattleTarget() == nullptr)
            {
                return;
            }

            const int n = ++votes[PMember->GetBattleTarget()];
            if (n > best)
            {
                best  = n;
                PMain = PMember->GetBattleTarget();
            }
        });
        // clang-format on
    }

    const auto now    = static_cast<int64_t>(nowSeconds());
    const auto asleep = [](CBattleEntity* PMob)
    {
        return PMob->StatusEffectContainer->HasStatusEffect({ xi::StatusEffect::SleepI, xi::StatusEffect::SleepIi, xi::StatusEffect::Lullaby });
    };

    // (alliances) with a kill order its first monster is the one being fought: never an add
    if (auto* PKill = KillTarget(ReadAlly()); PKill != nullptr)
    {
        PMain = PKill;
    }

    const auto foes = Foes(POwner->loc.p, reach + 10.0f);
    // (2026-12-14, soak S) an add is a monster that joins a fight: while nobody of the group fights anything yet (the player not
    // engaged, no member on a monster), the monster that attacks is the fight, not an add. Before, a sleeper slept the first
    // monster to attack an idle alliance the moment it did, and the tank woke it two seconds later.
    // (fix 5, review 3-A #8) only with the alliance or the sleep duty: a plain party's "Wake to act" add rule as before
    const auto allyNow = ReadAlly();
    if ((allyNow.party != 0 || allyNow.sleep != 0) && PMain == nullptr && std::ranges::none_of(foes, [this](const CBattleEntity* PFoe) { return PFoe != nullptr && SomebodyFights(PFoe); }))
    {
        return out;
    }

    for (auto* PFoe : foes)
    {
        if (PFoe == nullptr || PFoe->isDead())
        {
            continue;
        }

        // XI: Forever Offline (2026-12-03, Discord Syfin: an add was slept outside the camp, where the others never go): at a camp
        // only an add inside the camp's fight reach is a target; roaming, every add as before (InCampOrRoaming)
        if (!InCampOrRoaming(PFoe))
        {
            continue;
        }

        auto& tries = m_AddTries[PFoe->id];
        at::Candidate c;
        c.asleep        = asleep(PFoe);
        // (2026-12-18, Discord Jaymz) the monster the camp's puller brought (SQUAD_CAMP_FOCUS, as bots.lua campTarget reads it)
        // is the fight too. (2026-12-19, Discord tealeah) not while the party fights another one and nobody but this mate is on
        // it: that is a link, to be slept (FocusIsFight)
        const uint32 campFocus = PMaster->GetLocalVar("SQUAD_CAMP_FOCUS");
        const bool   isFocus   = campFocus != 0 && PFoe->objtype == TYPE_MOB && PFoe->targid == campFocus;
        const bool   held      = isFocus && sleepOnly && SomebodyFights(PFoe, true);
        c.isMainTarget         = PFoe == PMain || at::FocusIsFight(isFocus, PMain != nullptr, held, sleepOnly);
        c.inReach       = distance(POwner->loc.p, PFoe->loc.p) <= reach + PFoe->modelHitboxSize;
        c.reservedOther = at::ReservedByOther(PFoe->GetLocalVar(at::VarBy), PFoe->GetLocalVar(at::VarUntil), POwner->id, now);
        c.backedOff     = !ignoreTries && at::BackedOff(tries, now);
        if (c.asleep)
        {
            tries = at::Tries{}; // (asleep: the resists before do not count any more)
        }

        if (allowAsleep)
        {
            c.asleep = false; // (counted as awake for this rule)
        }

        if (ignoreHolds)
        {
            c.reservedOther = false;
        }

        if (at::Eligible(c))
        {
            out.push_back(PFoe);
        }
    }

    std::stable_sort(out.begin(), out.end(), [this](const CBattleEntity* a, const CBattleEntity* b)
                     { return distance(POwner->loc.p, a->loc.p) < distance(POwner->loc.p, b->loc.p); });
    return out;
}

// (F10, 2026-11-27) maxTier: the highest tier of a family the burst may use (1 = Fire, 2 = Fire II ...; 0 = no cap, as
// before). The tier of a spell is its place in its family: the family's spells have consecutive ids (Fire 144-148,
// Banish 28-30, Holy 21-22, Drain 245-246). With a cap the best spell at or below it is chosen by the same rules, so a
// lower tier is used when the capped one is missing, short of MP, recasting, or too slow for the window.
auto CGambitsContainer::BestBurstSpell(CBattleEntity* target, const uint32 maxTier) -> Maybe<xi::Spell>
{
    if (target == nullptr || Spells() == nullptr)
    {
        return std::nullopt;
    }

    const auto tierOf = [](CSpell* PSpell) -> uint32
    {
        uint32       tier   = 1;
        const auto   family = PSpell->getSpellFamily();
        auto         id     = static_cast<uint16>(PSpell->getID());
        while (id > 1 && tier < 16)
        {
            CSpell* PLower = spell::GetSpell(static_cast<xi::Spell>(--id));
            if (PLower == nullptr || PLower->getSpellFamily() != family)
            {
                break;
            }

            ++tier;
        }

        return tier;
    };

    CStatusEffect* PSCEffect = target->StatusEffectContainer->GetStatusEffect(xi::StatusEffect::Skillchain, 0);
    if (PSCEffect == nullptr || PSCEffect->GetTier() == 0)
    {
        return std::nullopt;
    }

    const auto now = timer::now();
    const auto end = PSCEffect->GetStartTime() + PSCEffect->GetDuration();
    if (end <= now)
    {
        return std::nullopt;
    }

    const auto remaining = end - now;

    // clang-format off
    // (2026-11-30, the owner: magic bursts for more jobs) the elemental Ninjutsu of each element too (Katon ... Suiton: Ichi /
    // Ni / San): the server's damage_spell.lua lets them burst like elemental magic. A mate that knows both (RDM/NIN) still
    // prefers its elemental magic (see `kind` below).
    static const std::array<std::pair<xi::Element, std::array<xi::SpellFamily, 2>>, 8> families = { {
        { xi::Element::Fire,    { xi::SpellFamily::Fire,     xi::SpellFamily::Katon } },
        { xi::Element::Ice,     { xi::SpellFamily::Blizzard, xi::SpellFamily::Hyoton } },
        { xi::Element::Wind,    { xi::SpellFamily::Aero,     xi::SpellFamily::Huton } },
        { xi::Element::Earth,   { xi::SpellFamily::Stone,    xi::SpellFamily::Doton } },
        { xi::Element::Thunder, { xi::SpellFamily::Thunder,  xi::SpellFamily::Raiton } },
        { xi::Element::Water,   { xi::SpellFamily::Water,    xi::SpellFamily::Suiton } },
        { xi::Element::Light,   { xi::SpellFamily::Banish,   xi::SpellFamily::Holy } },
        { xi::Element::Dark,    { xi::SpellFamily::Drain,    xi::SpellFamily::None } },
    } };
    static const std::array<xi::Mod, 8> resistRank = {
        xi::Mod::FIRE_RES_RANK, xi::Mod::ICE_RES_RANK, xi::Mod::WIND_RES_RANK, xi::Mod::EARTH_RES_RANK,
        xi::Mod::THUNDER_RES_RANK, xi::Mod::WATER_RES_RANK, xi::Mod::LIGHT_RES_RANK, xi::Mod::DARK_RES_RANK,
    };
    // clang-format on

    std::vector<xi::Element> elements;
    for (const auto type : resonanceOf(PSCEffect))
    {
        if (type == xi::SkillchainType::None)
        {
            continue;
        }

        for (const auto element : battleutils::GetSkillchainMagicElement(type))
        {
            if (std::ranges::find(elements, element) == elements.end())
            {
                elements.emplace_back(element);
            }
        }
    }

    // XI: Forever Offline (alliances, 2026-12-13): "mb <element>" limits the bursts to one element (ALLY_MB, an xi::Element)
    if (const uint32 only = POwner->GetLocalVar(squad::alliance::VarBurst); only != 0)
    {
        std::erase_if(elements, [only](const xi::Element element)
                      {
                          return static_cast<uint32>(element) != only;
                      });
    }

    Maybe<xi::Spell>  best;
    int32           bestResist = 0;
    int32           bestKind   = 0; // (1 = elemental magic, 0 = Ninjutsu: the magic comes first at the same resistance)
    uint16          bestId     = 0;
    timer::duration bestCast   = 0s;
    bool            bestNuke   = true;
    for (const auto element : elements)
    {
        const auto entry = std::ranges::find_if(families, [&](const auto& e) { return e.first == element; });
        if (entry == families.end() || element < xi::Element::Fire || element > xi::Element::Dark)
        {
            continue;
        }

        if (CMobSpellContainer::ElementalAbsorption(target, element) >= 100)
        {
            continue;
        }

        const int32 resist = target->getMod(resistRank[static_cast<size_t>(element) - 1]);
        for (const auto family : entry->second)
        {
            if (family == xi::SpellFamily::None)
            {
                continue;
            }

            for (const auto id : Spells()->m_damageList)
            {
                CSpell* PSpell = spell::GetSpell(id);
                if (PSpell == nullptr || PSpell->getSpellFamily() != family || !Spells()->GetAvailable(id).has_value())
                {
                    continue;
                }

                if (maxTier > 0 && tierOf(PSpell) > maxTier)
                {
                    continue; // (F10) above the rule's cap
                }

                const auto cast = EstimatedCastTime(PSpell);
                if (cast + MagicBurstMargin > remaining)
                {
                    continue; // would land after the window
                }

                const auto  spellId = static_cast<uint16>(id);
                const int32 kind    = PSpell->getSkillType() == xi::SkillType::Ninjutsu ? 0 : 1;
                const auto  castMs  = std::chrono::duration_cast<std::chrono::milliseconds>(cast).count();
                const auto  bestMs  = std::chrono::duration_cast<std::chrono::milliseconds>(bestCast).count();
                // (2026-12-10, Discord Drekster) Banish, Holy and Drain only when no real nuke of the window fits; (Discord
                // FalconX51 / the owner) but a main White Mage takes its own Banish / Holy first, a main Ninja its own Ninjutsu
                // (squad_burst_pick.h FirstInBurst)
                const bool divine    = family == xi::SpellFamily::Banish || family == xi::SpellFamily::Holy;
                const auto burstMain = POwner->GetMJob() == xi::Job::WHM   ? squad::burst::BurstMain::WhiteMage
                                       : POwner->GetMJob() == xi::Job::NIN ? squad::burst::BurstMain::Ninja
                                                                           : squad::burst::BurstMain::Other;
                const bool nuke = squad::burst::FirstInBurst(burstMain, divine, family == xi::SpellFamily::Drain, kind == 0);
                const bool better = !best.has_value() ||
                                    squad::burst::Better({ resist, kind, spellId, castMs, nuke }, { bestResist, bestKind, bestId, bestMs, bestNuke });
                if (better)
                {
                    best       = id;
                    bestResist = resist;
                    bestKind   = kind;
                    bestId     = spellId;
                    bestCast   = cast;
                    bestNuke   = nuke;
                }
            }
        }
    }

    return best;
}

// XI: Forever Offline (job expansion): a squad thief's Rule Set uses Sneak Attack / Trick Attack before its weapon skill
// (squad.lua sets SQUAD_SATA_WSHOLD when such a rule needs TP). The weapon skill waits - TP is kept - while:
//  - the hold window has not run out (SQUAD_WS_HOLD_UNTIL, at most 8 s from its start; squad.lua ends it early, e.g. when
//    the thief takes the enemy's attention or the request is cancelled), and
//  - neither effect is on yet (once it is, the weapon skill goes and consumes it), and
//  - TP is below 3000 (the engine's release: TP is never held for ever), and
//  - no skillchain can be closed now (a closing opportunity is never given up for the position).
// The hold starts here, the moment the weapon skill would otherwise go, if Sneak Attack or Trick Attack is ready.
auto CGambitsContainer::HoldWeaponSkill(CBattleEntity* target) -> bool
{
    if (POwner->GetLocalVar("SQUAD_SATA_WSHOLD") == 0 || POwner->health.tp >= 3000 || target == nullptr)
    {
        return false;
    }

    if (POwner->StatusEffectContainer->HasStatusEffect({ xi::StatusEffect::SneakAttack, xi::StatusEffect::TrickAttack }))
    {
        return false;
    }

    auto* PSCEffect = target->StatusEffectContainer->GetStatusEffect(xi::StatusEffect::Skillchain);
    if (PSCEffect != nullptr && PSCEffect->GetTier() == 0 && PSCEffect->GetStartTime() + 3s < timer::now())
    {
        // a window to close: the weapon skill (if it closes) is worth more than the position. (2026-11-23, option B) One
        // exception: the thief already stands in position for its ability (READY) and the close still lands with the safety
        // margin even a whole rules pass later - then this one pass waits so the ability goes first. Once per opening.
        const uint32 readyAbility = POwner->GetLocalVar("SQUAD_SATA_READY");
        auto*        PReady       = readyAbility != 0 ? ability::GetAbility(static_cast<xi::JobAbility>(readyAbility)) : nullptr;
        const auto   opening      = CloserOpening(target);
        if (PReady != nullptr && opening.has_value() && m_sataHeldOpening != PSCEffect->GetStartTime() &&
            sata::MayHoldOpenWindow(opening->first, opening->second, timer::count_milliseconds(battleutils::GetAnimationLock(PReady->getActionType(), std::to_underlying(PReady->getAnimationID())).value_or(0ms))))
        {
            m_sataHeldOpening = PSCEffect->GetStartTime();
            if (WeaponSkillsByRules())
            {
                m_sataHeldPassAt = timer::now() + std::chrono::milliseconds(sata::RuleHoldPassMs);
            }

            return true;
        }

        // (2026-12-14, Discord Jaymz) weapon skills by rules: the rule asked for its ability for this opening, so the close waits
        // for it while there is time (gambits_sata.h RuleCloseWaits)
        auto*       PAsked    = m_sataReqAbility != 0 ? ability::GetAbility(static_cast<xi::JobAbility>(m_sataReqAbility)) : nullptr;
        const bool  requested = PAsked != nullptr && m_sataReqOpening == PSCEffect->GetStartTime() && POwner->GetLocalVar("SQUAD_SATA_REQ") == m_sataReqAbility;
        if (requested && opening.has_value() &&
            sata::RuleCloseWaits(WeaponSkillsByRules(), requested, POwner->GetLocalVar("SQUAD_SATA_BLOCK") > nowSeconds(), opening->first, opening->second,
                                 timer::count_milliseconds(battleutils::GetAnimationLock(PAsked->getActionType(), std::to_underlying(PAsked->getAnimationID())).value_or(0ms))))
        {
            m_sataHeldPassAt = timer::now() + std::chrono::milliseconds(sata::RuleHoldPassMs);
            return true;
        }

        return false;
    }

    const uint32 now   = nowSeconds();
    const uint32 until = POwner->GetLocalVar("SQUAD_WS_HOLD_UNTIL");
    if (until != 0)
    {
        return now < until;
    }

    auto ready = [&](xi::JobAbility id)
    {
        const auto* PAbility = ability::GetAbility(id);
        // (owner, 2026-12-07) weapon skills by rules: only an ability a rule could use now is waited for (a Trick Attack
        // rule that needs a tank in the party does not hold the weapon skill 8 s when there is none)
        return PAbility != nullptr && ability::CanLearnAbility(POwner, std::to_underlying(id)) &&
               !m_Host->HasAbilityRecast(std::to_underlying(id)) && (!WeaponSkillsByRules() || AbilityRuleHolds(static_cast<uint16>(id)));
    };

    // (2026-11-23) only when the weapon skill would really go now: a closer still waiting for its window or its TP, or an
    // opener waiting for a partner, does not use up the hold (or ask for Sneak/Trick Attack) before its weapon skill is due
    if ((ready(xi::JobAbility::SneakAttack) || ready(xi::JobAbility::TrickAttack)) && WeaponSkillWouldFire())
    {
        POwner->SetLocalVar("SQUAD_WS_HOLD_UNTIL", now + 8);
        return true;
    }

    return false;
}

// XI: Forever Offline (2026-11-23, final batch): the start of the opening (tier-0 skillchain effect) on the target, if any
auto CGambitsContainer::SataOpeningStart(const CBattleEntity* target) const -> std::optional<timer::time_point>
{
    if (target == nullptr)
    {
        return std::nullopt;
    }

    auto* PSCEffect = target->StatusEffectContainer->GetStatusEffect(xi::StatusEffect::Skillchain);
    if (PSCEffect == nullptr || PSCEffect->GetTier() != 0)
    {
        return std::nullopt;
    }

    return PSCEffect->GetStartTime();
}

// XI: Forever Offline (2026-11-23, final batch I-B, gambits_sata.h UseWhenReady): completes the Sneak/Trick Attack the rule
// requested for the opening now on the target, on the tick the squad reports the thief in position. Not a new rule: only the
// request the rule's gate made on a pass for this same opening (where no earlier rule acted), with every condition of the use
// checked again. Uses the ability the way the rule does and arms the same follow-up. Returns true when it was used.
auto CGambitsContainer::TryUseSataWhenReady(const timer::time_point tick, const bool busy) -> bool
{
    if (m_sataReqAbility == 0 || m_sataFollowUp)
    {
        return false; // (nothing requested by a closer rule: every other mate, trust and player stops here)
    }

    const uint32 pending = POwner->GetLocalVar("SQUAD_SATA_REQ");
    if (pending != m_sataReqAbility)
    {
        if (pending == 0)
        {
            m_sataReqAbility = 0; // (the squad cancelled it, or it was used: nothing left to complete)
        }
        return false;
    }

    auto*      target   = POwner->GetBattleTarget();
    const auto start    = SataOpeningStart(target);
    const auto opening  = CloserOpening(target);
    const auto ability  = static_cast<uint16>(pending);
    auto*      PAbility = ability::GetAbility(static_cast<xi::JobAbility>(ability));
    if (PAbility == nullptr || !opening.has_value() || !start.has_value())
    {
        return false; // (the opening is gone: the request is not used for anything else)
    }

    const bool authorized = *start == m_sataReqOpening && m_sataReqClean;
    const bool eligible   = (ability == std::to_underlying(xi::JobAbility::SneakAttack) || ability == std::to_underlying(xi::JobAbility::TrickAttack)) && POwner->GetLocalVar("SQUAD_SATA_MANAGED") != 0 &&
                          POwner->GetLocalVar("SQUAD_SATA_WSHOLD") != 0 && POwner->health.tp >= 1000 && target->isAlive() &&
                          POwner->GetLocalVar("SQUAD_SATA_TGT") == target->id && ability::CanLearnAbility(POwner, static_cast<uint16>(ability));
    const bool effectOn = POwner->StatusEffectContainer->HasStatusEffect({ xi::StatusEffect::SneakAttack, xi::StatusEffect::TrickAttack });
    const bool onRecast = m_Host->HasAbilityRecast(ability);
    const bool locked   = busy || POwner->PAI->IsCurrentState<CInactiveState>();
    const auto step     = sata::CloserSaStep(opening->first, opening->second, timer::count_milliseconds(battleutils::GetAnimationLock(PAbility->getActionType(), std::to_underlying(PAbility->getAnimationID())).value_or(0ms)));
    if (!sata::UseWhenReady(authorized, POwner->GetLocalVar("SQUAD_SATA_READY") == pending, eligible, effectOn, onRecast, locked, m_sataFollowUp, step))
    {
        return false;
    }

    // the ability's own target, as the rule path picks it (Sneak/Trick Attack: the mate itself)
    CBattleEntity* abilityTarget = PAbility->getValidTarget() == xi::TargetType::Self ? static_cast<CBattleEntity*>(POwner) : target;
    auto*          controller    = m_Host.get();
    if (!controller->Ability(abilityTarget->entityId(), ability))
    {
        return false; // (refused: the rule pass may still try it, as before)
    }

    m_sataFollowUp      = true;
    m_sataFollowUpUntil = tick + std::chrono::milliseconds(sata::FollowUpWindowMs);
    m_sataUsedAbility   = ability;
    m_sataUsedAt        = timer::now();
    m_sataReqAbility    = 0;
    m_sataStackTried    = true; // (a closer's opening: one ability at most, the close comes first)
    PauseAttacksForSata(tick);
    return true;
}

// XI: Forever Offline (2026-12-09, Discord blitz: Smart Heal, Smart Status Removal): the spell of a "Cure to fit" or "Remove
// ailment" rule. The choice is made in Lua, where the cure formula and the ailment table are (squad_smart.lua):
// xi.squad.smartSpell(member, target, arg, n) gives the n-th candidate spell id, best first, 0 when there are no more. The
// first one the member can cast now (known, MP, recast: GetAvailable) is the rule's spell; none means the rule does not act
// and the next rule is tried. At most MaxCandidates questions, only when the rule's conditions already hold.
auto CGambitsContainer::SquadPickSpell(CBattleEntity* target, const uint32 arg) -> Maybe<xi::Spell>
{
    bool leftProtect = false; // (Protectra is left to another mate: no Protect in its place either)
    bool leftShell   = false;
    constexpr uint32 MaxCandidates = 16; // (one for each tick of "Keep buffs up")
    const uint32     kind          = PickKind(arg);
    const bool       several       = kind == PickKindBuffs || kind == PickKindBuffsEarly || kind == PickKindWeaken;
    if (target == nullptr || Spells() == nullptr)
    {
        return std::nullopt;
    }

    // (2026-12-26) one Curaga at a time: it heals the same members whoever of them it is cast on, so a second healer waits to see
    // what the first one left
    if (kind == PickKindCuragaFit && castpolicy::AnotherCasts(Master(), POwner, xi::SpellFamily::Curaga))
    {
        return std::nullopt;
    }

    for (uint32 n = 1; n <= MaxCandidates; ++n)
    {
        const auto id = luautils::callGlobal<uint32>("xi.squad.smartSpell", POwner, target, arg, n);
        if (id == 0 || id > 0xFFFF)
        {
            break;
        }

        // (alliances) a member of another party: only a spell the game lets reach it (Erase stays in the party)
        if (!CanReachMember(spell::GetSpell(static_cast<xi::Spell>(id)), target))
        {
            continue;
        }

        // (2026-12-26) several different spells: one held back (damage under a hold call), or on its way from another mate, leaves
        // the turn to the next ticked one
        if (several)
        {
            CSpell* PSpell = spell::GetSpell(static_cast<xi::Spell>(id));
            if (PSpell == nullptr || (m_pickNoDamage && squad::alliance::IsDamage(SpellCategory(PSpell))))
            {
                continue;
            }

            // (left to a mate with a higher tier, or another mate is casting it now: either way it covers this member too)
            const auto family = PSpell->getSpellFamily();
            if (castpolicy::CoveredByAnother(Master(), target, PSpell) || (m_pickLeavesAreaBuff && LeaveAreaBuff(static_cast<xi::Spell>(id), m_pickTick)))
            {
                leftProtect = leftProtect || family == xi::SpellFamily::Protectra;
                leftShell   = leftShell || family == xi::SpellFamily::Shellra;
                continue;
            }

            if ((leftProtect && family == xi::SpellFamily::Protect) || (leftShell && family == xi::SpellFamily::Shell))
            {
                continue;
            }
        }

        if (const auto available = Spells()->GetAvailable(static_cast<xi::Spell>(id)); available.has_value())
        {
            return available;
        }
    }

    return std::nullopt;
}

// XI: Forever Offline (2026-12-08, Discord Tetsu "Squad: SATA Bug" / the owner; gambits_sata.h MayStack): a paired Sneak or
// Trick Attack was used and its animation is over - the tick the weapon skill would start. If the mate's set also has a rule
// for the other of the two whose conditions hold now, and it is ready, it is used first, the same way (a completed ability
// state may be replaced); the follow-up then waits for it and starts the weapon skill with both effects on. One try per
// weapon skill. Returns true when the second ability was used.
auto CGambitsContainer::TryStackSata(const timer::time_point tick) -> bool
{
    auto* target = POwner->GetBattleTarget();
    if (m_sataStackTried || target == nullptr || (m_sataUsedAbility != std::to_underlying(xi::JobAbility::SneakAttack) && m_sataUsedAbility != std::to_underlying(xi::JobAbility::TrickAttack)))
    {
        return false;
    }

    const uint16 other       = m_sataUsedAbility == std::to_underlying(xi::JobAbility::SneakAttack) ? std::to_underlying(xi::JobAbility::TrickAttack) : std::to_underlying(xi::JobAbility::SneakAttack);
    const auto   otherEffect = other == std::to_underlying(xi::JobAbility::SneakAttack) ? xi::StatusEffect::SneakAttack : xi::StatusEffect::TrickAttack;
    auto*        PAbility    = ability::GetAbility(static_cast<xi::JobAbility>(other));
    // (as squad_jobs.lua J.thiefManaged for a position-free mate: melee reach; Trick Attack needs the enemy to fight someone)
    const bool inReach = sata::InSwingReach(distance(POwner->loc.p, target->loc.p), POwner->GetMeleeRange(target)) &&
                         (other != std::to_underlying(xi::JobAbility::TrickAttack) || target->GetBattleTarget() != nullptr);
    // (2026-12-14) an opening to close: one ability at most, except by the rules while the second one still fits before the close
    const auto opening       = CloserOpening(target);
    const bool closeInTheWay = opening.has_value() && PAbility != nullptr &&
                               !sata::StackLeavesClose(WeaponSkillsByRules(), opening->first, opening->second, timer::count_milliseconds(battleutils::GetAnimationLock(PAbility->getActionType(), std::to_underlying(PAbility->getAnimationID())).value_or(0ms)));
    if (PAbility == nullptr ||
        !sata::MayStack(battleutils::IsSquadPositionFree(POwner), false, closeInTheWay,
                        POwner->StatusEffectContainer->HasStatusEffect(otherEffect), ability::CanLearnAbility(POwner, other),
                        m_Host->HasAbilityRecast(other), AbilityRuleHolds(other), inReach, static_cast<uint16>(POwner->health.tp)))
    {
        return false;
    }

    m_sataStackTried = true; // (one try: refused or not, the weapon skill is next)
    if (!m_Host->Ability(POwner->entityId(), other))
    {
        return false;
    }

    m_sataFollowUpUntil = tick + std::chrono::milliseconds(sata::FollowUpWindowMs);
    m_sataUsedAbility   = other;
    m_sataUsedAt        = timer::now();
    return true;
}

// XI: Forever Offline (2026-12-08, the owner: "can we keep an auto attack from eating them?"): from a paired Sneak/Trick
// Attack until its weapon skill has gone, the mate does not swing (CBattleEntity::CanAttack reads the controller's switch),
// so nothing but the weapon skill can use the effect. What the switch was before (the mate's own Attack setting) comes back
// afterwards; never paused longer than sata::AttackPauseMs.
void CGambitsContainer::PauseAttacksForSata(const timer::time_point tick)
{
    auto* PController = POwner->PAI->GetController();
    if (PController == nullptr)
    {
        return;
    }

    if (!m_sataPaused)
    {
        m_sataPausedWas  = PController->IsAutoAttackEnabled();
        m_sataPaused     = true;
        m_sataPauseUntil = tick + std::chrono::milliseconds(sata::AttackPauseMs);
        PController->SetAutoAttackEnabled(false);
    }
}

void CGambitsContainer::ResumeAttacksAfterSata(const timer::time_point tick)
{
    if (!sata::AttackPauseOver(m_sataPaused, m_sataFollowUp || m_sataAwaitWs, tick > m_sataPauseUntil))
    {
        return;
    }

    m_sataPaused  = false;
    m_sataAwaitWs = false; // (2026-12-21: past the limit, nothing is waited for any more)
    if (auto* PController = POwner->PAI->GetController(); PController != nullptr)
    {
        PController->SetAutoAttackEnabled(m_sataPausedWas);
    }
}

// XI: Forever Offline (2026-12-14, gambits_sata.h StackDue): the paired Sneak/Trick Attack used last is the current state, it has
// acted, its effect is on, and the shortest gap between the two is over
auto CGambitsContainer::SataStackDue() const -> bool
{
    if (m_sataUsedAbility == 0 || m_sataStackTried || !POwner->PAI->IsCurrentState<CAbilityState>())
    {
        return false;
    }

    auto*       state    = static_cast<CAbilityState*>(POwner->PAI->GetCurrentState());
    const auto* PAbility = state->GetAbility();
    const bool  paired   = PAbility != nullptr && std::to_underlying(PAbility->getID()) == m_sataUsedAbility;
    const bool  effectOn = POwner->StatusEffectContainer->HasStatusEffect({ xi::StatusEffect::SneakAttack, xi::StatusEffect::TrickAttack });
    return sata::StackDue(POwner->objtype == TYPE_PC, paired, state->IsCompleted(), effectOn, timer::count_milliseconds(timer::now() - m_sataUsedAt));
}

// XI: Forever Offline (2026-11-23, final batch I-C, gambits_sata.h AbilityEndsThisTick): the paired Sneak/Trick Attack used
// last is the current state, it has acted, its effect is on and its animation is over - the state ends in this tick's update
auto CGambitsContainer::SataAbilityEndsThisTick(const timer::time_point tick) const -> bool
{
    if (m_sataUsedAbility == 0 || !POwner->PAI->IsCurrentState<CAbilityState>())
    {
        return false;
    }

    auto* state    = static_cast<CAbilityState*>(POwner->PAI->GetCurrentState());
    auto* PAbility = state->GetAbility();
    if (PAbility == nullptr || std::to_underlying(PAbility->getID()) != m_sataUsedAbility)
    {
        return false;
    }

    const bool effectOn = POwner->StatusEffectContainer->HasStatusEffect({ xi::StatusEffect::SneakAttack, xi::StatusEffect::TrickAttack });
    return sata::AbilityEndsThisTick(true, state->IsCompleted(), effectOn, timer::count_milliseconds(tick - m_sataUsedAt),
                                     timer::count_milliseconds(PAbility->getCastTime()), timer::count_milliseconds(battleutils::GetAnimationLock(PAbility->getActionType(), std::to_underlying(PAbility->getAnimationID())).value_or(0ms)));
}

// XI: Forever Offline (2026-11-23, final batch R, gambits_sata.h WithdrawAfterWeaponSkill): a weapon skill just went. If it was
// the close of the opening a Sneak/Trick Attack was requested for, the thief stood in position and the effect is not on, the
// request is obsolete: withdrawn here (no backoff), as the rule gate does. Anything else is left to the squad, as before.
void CGambitsContainer::WithdrawSataAfterWeaponSkill(const CBattleEntity* target)
{
    const uint32 pending = POwner->GetLocalVar("SQUAD_SATA_REQ");
    const auto   start   = SataOpeningStart(target);
    const bool   same    = start.has_value() && *start == m_sataReqOpening;
    const bool   effect  = POwner->StatusEffectContainer->HasStatusEffect({ xi::StatusEffect::SneakAttack, xi::StatusEffect::TrickAttack });
    if (sata::WithdrawAfterWeaponSkill(POwner->GetLocalVar("SQUAD_SATA_MANAGED") != 0, pending, m_sataReqAbility, same,
                                       POwner->GetLocalVar("SQUAD_SATA_READY"), effect))
    {
        POwner->SetLocalVar("SQUAD_SATA_REQ", 0);
        POwner->SetLocalVar("SQUAD_SATA_TGT", 0);
        POwner->SetLocalVar("SQUAD_SATA_READY", 0); // (the squad sets READY again from the request on its next tick anyway)
    }
    m_sataReqAbility = 0;
}

// XI: Forever Offline (2026-12-09, Discord Jaymz "squad ws to fast": SAM under Meikyo Shisui, 4 Enpi at once, 1-2 skillchains)
// a weapon skill on a target whose skillchain effect (an opening or a formed chain) is under 3 s old neither closes nor
// continues it (battleutils.cpp: start + 3 s < now), it opens anew and the chain is lost. A squad mate (or a character run
// by the engine) waits for those 3 s and keeps its TP; the rules try again on the next pass, well inside the 10 s window.
auto CGambitsContainer::SkillchainTooFresh(const CBattleEntity* PTarget) const -> bool
{
    if (PTarget == nullptr || !m_Host->SquadRules())
    {
        return false;
    }

    auto* PSCEffect = PTarget->StatusEffectContainer->GetStatusEffect(xi::StatusEffect::Skillchain);
    return PSCEffect != nullptr && PSCEffect->GetStartTime() + 3s >= timer::now();
}

// XI: Forever Offline (2026-12-09, Discord Jaymz "Gambits: Parsing list wrong"): "out of combat" was "the owner and the player
// are not engaged", so a mate called while the party fought and the player had no weapon out ran its Out of combat rules
// (Protect) first. Now the owner's side counts: the owner, the player, the player's party and the player's mates.
auto CGambitsContainer::PartyFighting() const -> bool
{
    if (POwner->PAI->IsEngaged())
    {
        return true;
    }

    auto* PMaster = Master();
    if (PMaster == nullptr)
    {
        return false;
    }

    if (PMaster->PAI->IsEngaged())
    {
        return true;
    }

    for (auto* PMate : PMaster->PTrusts)
    {
        if (PMate != nullptr && PMate != POwner && PMate->isAlive() && PMate->PAI->IsEngaged())
        {
            return true;
        }
    }

    bool fighting = false;
    PMaster->ForParty([&](CBattleEntity* PMember) {
        if (!fighting && PMember != nullptr && PMember != PMaster && PMember->isAlive() && PMember->loc.zone == PMaster->loc.zone &&
            PMember->PAI->IsEngaged())
        {
            fighting = true;
        }
    });

    // XI: Forever Offline (alliances, 2026-12-13): the owner's side is its whole alliance (the player may sit in another party)
    if (!fighting && POwner->PParty != nullptr && POwner->PParty->m_PAlliance != nullptr)
    {
        ForOwnAlliance([&](CBattleEntity* PMember)
                       {
                           if (!fighting && PMember != nullptr && PMember->isAlive() && PMember->loc.zone == POwner->loc.zone && PMember->PAI->IsEngaged())
                           {
                               fighting = true;
                           }
                       });
    }

    return fighting;
}

auto CGambitsContainer::InTown() const -> bool
{
    const auto* PZone = POwner->loc.zone;
    return PZone != nullptr && POwner->PInstance == nullptr && (PZone->GetTypeMask() & xi::ZoneType::City) != xi::ZoneType::Unknown;
}

// ---------------------------------------------------------------------------------------------------------------------------
// XI: Forever Offline (alliances, 2026-12-13, squad_alliance.h; custom/proposals alliances-design.md section 6)
// ---------------------------------------------------------------------------------------------------------------------------

auto CGambitsContainer::HoldGates() const -> uint32
{
    namespace al        = squad::alliance;
    const auto* PTarget = POwner->GetBattleTarget();
    return al::LiftedGates(POwner->GetLocalVar(al::VarGates), POwner->GetLocalVar(al::VarLift), PTarget != nullptr ? PTarget->id : 0);
}

auto CGambitsContainer::ReadAlly() const -> AllyState
{
    namespace al = squad::alliance;
    AllyState ally;
    // (2026-12-15) switched off: all 0, as outside an alliance and its calls (the release)
    if (!al::SwitchedOn())
    {
        return ally;
    }

    ally.party   = POwner->GetLocalVar(al::VarParty);
    ally.gates   = HoldGates();
    ally.addGates = POwner->GetLocalVar(al::VarGates);
    ally.tank    = POwner->GetLocalVar(al::VarTank);
    ally.support = POwner->GetLocalVar(al::VarSupport);
    ally.burst   = POwner->GetLocalVar(al::VarBurst);
    ally.kill    = POwner->GetLocalVar(al::VarKill);
    ally.sleep   = POwner->GetLocalVar(al::VarSleep);
    ally.tactics = POwner->GetLocalVar(al::VarTactics);
    return ally;
}

// The owner's own party, with its trusts. A trust or squad mate: its master's party, as before. A character: its own party,
// because the player it answers to may sit in another party of the alliance (outside an alliance that is the same party).
void CGambitsContainer::ForOwnParty(const std::function<void(CBattleEntity*)>& fn) const
{
    if (auto* PChar = dynamic_cast<CCharEntity*>(POwner); PChar != nullptr)
    {
        PChar->ForPartyWithTrusts(fn);
        return;
    }

    if (auto* PMaster = Master(); PMaster != nullptr)
    {
        PMaster->ForPartyWithTrusts(fn);
    }
}

// Every member of the owner's alliance with their trusts, its own party first. Outside an alliance: its own party.
// (2026-12-14) With alliances switched off its own party too, in a game alliance of two players as well.
void CGambitsContainer::ForOwnAlliance(const std::function<void(CBattleEntity*)>& fn) const
{
    ForOwnParty(fn);
    const auto* PChar = dynamic_cast<CCharEntity*>(POwner);
    if (PChar == nullptr || PChar->PParty == nullptr || PChar->PParty->m_PAlliance == nullptr || !squad::alliance::SwitchedOn())
    {
        return;
    }

    for (auto* PParty : PChar->PParty->m_PAlliance->partyList)
    {
        if (PParty == nullptr || PParty == PChar->PParty)
        {
            continue;
        }

        for (auto* PMember : PParty->members)
        {
            fn(PMember);
        }

        for (auto* PMember : PParty->members)
        {
            if (auto* PCharMember = dynamic_cast<CCharEntity*>(PMember); PCharMember != nullptr)
            {
                for (auto* PTrust : PCharMember->PTrusts)
                {
                    fn(PTrust);
                }
            }
        }
    }
}

// The number of a party of the alliance: the number its members carry (ALLY_PARTY: 1 = the party of the player who formed
// the alliance, 2 and 3 as lined up, the same numbers for everyone in it; a second player's own members carry their
// party's number too). A party none of whose members carries a number is 1 when it holds the player the owner answers to
// (a single player with nothing formed, or alone in its party: as before), else 0 = not known.
auto CGambitsContainer::PartyNumber(const CParty* PParty) const -> uint32
{
    if (PParty == nullptr)
    {
        return 0;
    }

    const auto* PMaster     = Master();
    bool        holdsMaster = false;
    for (const auto* PMember : PParty->members)
    {
        if (PMember == nullptr)
        {
            continue;
        }

        if (const uint32 number = PMember->GetLocalVar(squad::alliance::VarParty); number != 0)
        {
            return number;
        }

        holdsMaster = holdsMaster || PMember == PMaster;
    }

    if (holdsMaster)
    {
        return 1;
    }

    return 0;
}

// Whom a rule's party target may mean now, in the order they are tried:
//  - the rule's scope when its action's data allows it (scope_wide): the whole alliance, or party 1-3;
//  - a rule left at its own party while the member is on a support call (ALLY_SUPPORT) and the action allows it: that
//    party first, then its own;
//  - everything else: its own party, as before.
auto CGambitsContainer::ScopeMembers(const Gambit_t& gambit, const AllyState& ally) const -> std::vector<CBattleEntity*>
{
    namespace al = squad::alliance;
    std::vector<CBattleEntity*> out;
    const auto                  add = [&](CBattleEntity* PMember)
    {
        if (PMember != nullptr && std::ranges::find(out, PMember) == out.end())
        {
            out.push_back(PMember);
        }
    };

    const auto addParty = [&](const uint32 number)
    {
        const auto* PChar = dynamic_cast<CCharEntity*>(POwner);
        if (PChar == nullptr || PChar->PParty == nullptr || PChar->PParty->m_PAlliance == nullptr)
        {
            // (no alliance: the owner's party is the only one; it counts as party 1)
            if (number == 1)
            {
                ForOwnParty(add);
            }

            return;
        }

        for (auto* PParty : PChar->PParty->m_PAlliance->partyList)
        {
            if (PParty == nullptr || PartyNumber(PParty) != number)
            {
                continue;
            }

            for (auto* PMember : PParty->members)
            {
                add(PMember);
            }

            for (auto* PMember : PParty->members)
            {
                if (auto* PCharMember = dynamic_cast<CCharEntity*>(PMember); PCharMember != nullptr)
                {
                    for (auto* PTrust : PCharMember->PTrusts)
                    {
                        add(PTrust);
                    }
                }
            }
        }
    };

    const auto scope = [&]
    {
        if (gambit.scope_wide)
        {
            return al::ScopeOf(gambit.scope);
        }

        return al::Scope::Own;
    }();

    switch (scope)
    {
        case al::Scope::Alliance:
            ForOwnAlliance(add);
            break;
        case al::Scope::Party1:
        case al::Scope::Party2:
        case al::Scope::Party3:
            addParty(static_cast<uint32>(scope));
            break;
        case al::Scope::Own:
            if (gambit.scope_wide && ally.support >= 1 && ally.support <= 3)
            {
                addParty(ally.support);
            }

            ForOwnParty(add);
            break;
    }

    return out;
}

// "support ptN" and a rule left at its own party: is this member of the party it supports (ScopeMembers puts both parties in)?
auto CGambitsContainer::ServedFirst(const Gambit_t& gambit, const AllyState& ally, const CBattleEntity* PMember) const -> bool
{
    if (ally.support < 1 || ally.support > 3 || !gambit.scope_wide || squad::alliance::ScopeOf(gambit.scope) != squad::alliance::Scope::Own)
    {
        return false;
    }

    const auto* PHolder = PMember->PMaster != nullptr ? PMember->PMaster : PMember; // (a trust stands in its player's party)
    return PHolder->PParty != nullptr && PartyNumber(PHolder->PParty) == ally.support;
}

// The monsters fighting the owner's side near a point. Outside an alliance: those fighting its player's party, as before
// (CTrustController::PartyFoes). In an alliance: those fighting any of its parties, each seen by one of its own members.
auto CGambitsContainer::Foes(const position_t& anchor, const float radius) const -> std::vector<CBattleEntity*>
{
    auto* PChar = dynamic_cast<CCharEntity*>(POwner);
    if (PChar == nullptr || PChar->PParty == nullptr || PChar->PParty->m_PAlliance == nullptr || !squad::alliance::SwitchedOn())
    {
        return CTrustController::PartyFoes(Master(), anchor, radius); // (2026-12-14: and with alliances switched off)
    }

    // (fix 5, review 3-A #7) PartyFoes answers for the whole game alliance by itself (trust_controller.cpp): one walk, seen
    // from the controller when he stands in this area (his spawn lists add the monsters only he sees), else from the owner
    auto* PSeer = [&]() -> CCharEntity*
    {
        auto* PMaster = dynamic_cast<CCharEntity*>(Master());
        if (PMaster != nullptr && PMaster->loc.zone == POwner->loc.zone && PMaster->PParty != nullptr &&
            PMaster->PParty->m_PAlliance == PChar->PParty->m_PAlliance)
        {
            return PMaster;
        }

        return PChar;
    }();
    std::vector<CBattleEntity*> out = CTrustController::PartyFoes(PSeer, anchor, radius);
    std::ranges::stable_sort(out, [&](const CBattleEntity* a, const CBattleEntity* b)
                             {
                                 return distance(a->loc.p, anchor) < distance(b->loc.p, anchor);
                             });
    return out;
}

// "Hold melee" and kiting stop the normal attacks without disengaging: the controller's switch CBattleEntity::CanAttack reads
// (the one the Auto-attack setting and the Sneak / Trick Attack pause use). What it was before comes back when the hold
// ends. A pet follows its master: it stops swinging too. A member under no hold: one local var read, nothing else.
void CGambitsContainer::ApplyHolds()
{
    namespace al    = squad::alliance;
    const bool hold = al::SwitchedOn() && (HoldGates() & (al::Gate::HoldMelee | al::Gate::Kiting)) != 0;
    if (!hold && !m_holdPaused)
    {
        return;
    }

    auto* PController = POwner->PAI->GetController();
    if (PController == nullptr)
    {
        return;
    }

    CController* PPetController = nullptr;
    if (POwner->PPet != nullptr && POwner->PPet->PAI != nullptr && !POwner->PPet->isDead())
    {
        PPetController = POwner->PPet->PAI->GetController();
    }

    if (hold)
    {
        if (!m_holdPaused)
        {
            m_holdPaused    = true;
            m_holdPausedWas = PController->IsAutoAttackEnabled();
            if (m_sataPaused)
            {
                m_holdPausedWas = m_sataPausedWas; // (paused for a Sneak / Trick Attack right now: what it was before that)
            }
        }
        else if (PController->IsAutoAttackEnabled())
        {
            m_holdPausedWas = true; // (switched on again meanwhile: the rules were built anew, or the pause above ended)
        }

        PController->SetAutoAttackEnabled(false);
        if (PPetController != nullptr)
        {
            // (review E4) the pet's own setting is kept, for each pet the hold meets (one called during the hold too)
            m_holdPet = al::HoldPet(m_holdPet, POwner->PPet->id, PPetController->IsAutoAttackEnabled());
            PPetController->SetAutoAttackEnabled(false);
        }

        return;
    }

    ReleaseHolds(false);
}

// The hold is over (its gate cleared), or the rules are gone while it stood (review E4: Gambits switched off, the member
// released or its set removed; no tick of the engine would give them back): the owner's normal attacks as they were before
// it, and the pet's as that pet had them (a pet called since then keeps its own).
void CGambitsContainer::ReleaseHolds(const bool rulesGone)
{
    if (!m_holdPaused || POwner->PAI == nullptr)
    {
        return;
    }

    m_holdPaused      = false;
    const auto kept   = m_holdPet;
    m_holdPet         = {};
    auto* PController = POwner->PAI->GetController();
    if (PController == nullptr)
    {
        return;
    }

    // (the rules gone: no tick ends a Sneak / Trick Attack pause either; what was before both comes back now)
    if (m_sataPaused && rulesGone)
    {
        m_sataPaused = false;
        PController->SetAutoAttackEnabled(m_holdPausedWas);
    }
    else if (m_sataPaused)
    {
        m_sataPausedWas = m_holdPausedWas; // (the Sneak / Trick Attack pause gives it back)
    }
    else
    {
        PController->SetAutoAttackEnabled(m_holdPausedWas);
    }

    if (POwner->PPet == nullptr || POwner->PPet->PAI == nullptr)
    {
        return;
    }

    auto*      PPetController = POwner->PPet->PAI->GetController();
    const auto back           = squad::alliance::PetBack(kept, POwner->PPet->id);
    if (PPetController != nullptr && back.has_value())
    {
        PPetController->SetAutoAttackEnabled(*back);
    }
}

// The kill target: the first of the kill order (ALLY_KILL), when it is a living monster of this zone. Not while the player's
// one-off attack order stands ("attack <t>": SQUAD_ATTACK_TARGET on the player; the members fight that monster, then come
// back to the kill order).
auto CGambitsContainer::KillTarget(const AllyState& ally) const -> CBattleEntity*
{
    if (ally.kill == 0 || POwner->loc.zone == nullptr)
    {
        return nullptr;
    }

    auto* PMob = dynamic_cast<CMobEntity*>(POwner->GetEntity(static_cast<uint16>(ally.kill & 0xFFF), TYPE_MOB | TYPE_PET));
    if (PMob == nullptr || PMob->id != ally.kill || PMob->isDead() || PMob->allegiance != xi::Allegiance::Mob)
    {
        return nullptr;
    }

    if (const auto* PMaster = Master(); PMaster != nullptr)
    {
        const uint32 ordered = PMaster->GetLocalVar("SQUAD_ATTACK_TARGET");
        if (ordered != 0 && ordered != PMob->targid)
        {
            return nullptr;
        }
    }

    // ("attack <t>" in party chat: the order stands on the members that line reached, bots.lua xi.bots.memberOrder)
    if (const uint32 ordered = POwner->GetLocalVar("SQUAD_ORDER_TARGET"); ordered != 0 && ordered != PMob->targid)
    {
        return nullptr;
    }

    return PMob;
}

// Somebody of the owner's alliance is on this monster now: a member (or its pet) fights it, a damage spell is being cast
// on it or a weapon skill used on it; the players count as the members do. Such a monster is never an add for the sleep
// duty (owner, 2026-12-14: the duty is on by default in a formed alliance): with the parties on different monsters one
// party's sleeper put the monster another party fought to sleep, that party woke it, and so on.
// othersOnly: somebody other than the owner (and its pet)
auto CGambitsContainer::SomebodyFights(const CBattleEntity* PMob, const bool othersOnly) const -> bool
{
    bool found = false;
    ForOwnAlliance([&](CBattleEntity* PMember)
                   {
                       if (found || PMember == nullptr || PMember->isDead() || PMember->PAI == nullptr || PMember->loc.zone != POwner->loc.zone ||
                           (othersOnly && PMember == POwner))
                       {
                           return;
                       }

                       if (PMember->PAI->IsEngaged() && PMember->GetBattleTarget() == PMob)
                       {
                           found = true;
                       }
                       else if (PMember->PPet != nullptr && PMember->PPet->PAI != nullptr && PMember->PPet->PAI->IsEngaged() &&
                                PMember->PPet->GetBattleTarget() == PMob)
                       {
                           found = true;
                       }
                       else if (PMember->PAI->IsCurrentState<CMagicState>())
                       {
                           auto* PState = static_cast<CMagicState*>(PMember->PAI->GetCurrentState());
                           found        = PState->target().resolve() == PMob && squad::alliance::IsDamage(SpellCategory(PState->GetSpell()));
                       }
                       else if (PMember->PAI->IsCurrentState<CWeaponSkillState>())
                       {
                           found = PMember->PAI->GetCurrentState()->target().resolve() == PMob;
                       }
                   });
    return found;
}

// A sleeping monster the sleep safety protects (squad_alliance.h): for a member in an alliance, with a kill order or on
// sleep duty every sleeping monster; for anyone else only one put to sleep under the sleep duty.
auto CGambitsContainer::GuardedAsleep(const CBattleEntity* PMob, const AllyState& ally) const -> bool
{
    if (PMob == nullptr || PMob->objtype != TYPE_MOB || !IsAsleep(PMob))
    {
        return false;
    }

    return ally.party != 0 || ally.kill != 0 || ally.sleep != 0 || PMob->GetLocalVar(squad::alliance::VarSlept) != 0;
}

// an area of this radius around that point would reach a guarded sleeping monster other than the kill target
auto CGambitsContainer::SleeperInArea(const position_t& center, const float radius, const CBattleEntity* PKill, const AllyState& ally) const -> bool
{
    for (const auto* PFoe : Foes(center, radius))
    {
        if (PFoe != PKill && GuardedAsleep(PFoe, ally))
        {
            return true;
        }
    }

    return false;
}

// A weapon skill that may not be used now: its kind is held (a melee weapon's under "hold melee", a bow's or a gun's under
// "hold magic", both while kiting), or it is an area weapon skill that would wake a guarded sleeping monster.
auto CGambitsContainer::WeaponSkillHeld(const CWeaponSkill* PWeaponSkill, CBattleEntity* target) -> bool
{
    namespace al = squad::alliance;
    if (PWeaponSkill == nullptr || target == nullptr)
    {
        return false;
    }

    const auto ally     = ReadAlly();
    const auto type     = static_cast<xi::SkillType>(PWeaponSkill->getType());
    const auto category = [&]
    {
        if (type == xi::SkillType::Archery || type == xi::SkillType::Marksmanship || type == xi::SkillType::Throwing)
        {
            return al::Category::Magic;
        }

        return al::Category::Melee;
    }();

    if (al::Held(category, ally.gates, false))
    {
        return true;
    }

    if (PWeaponSkill->isAoE())
    {
        const CBattleEntity* PKill = KillTarget(ally);
        if (PKill == nullptr)
        {
            PKill = POwner->GetBattleTarget();
        }

        return SleeperInArea(target->loc.p, PWeaponSkill->getRadius(), PKill, ally);
    }

    return false;
}

// A spell on a party member: one of the owner's own party always; a member of another party only when the spell's data
// reaches the alliance (or the dead, for a fallen member). Anyone else (the owner, a monster): yes.
auto CGambitsContainer::CanReachMember(const CSpell* PSpell, const CBattleEntity* target) const -> bool
{
    if (PSpell == nullptr || target == nullptr || target == POwner || target->objtype == TYPE_MOB || POwner->PParty == nullptr ||
        POwner->PParty->m_PAlliance == nullptr)
    {
        return true; // (outside an alliance every member a rule can pick is of the owner's own party)
    }

    bool own = false;
    ForOwnParty([&](const CBattleEntity* PMember)
                {
                    own = own || PMember == target;
                });
    if (own)
    {
        return true;
    }

    const auto wanted = [&]
    {
        if (target->isDead())
        {
            return xi::TargetType::PlayerDead;
        }

        return xi::TargetType::PlayerAlliance;
    }();
    return (PSpell->getValidTarget() & wanted) != xi::TargetType::None;
}

// (2026-12-14, soak S; fix 5, review 3-A #2) another member is already casting a Cure on this member (a Cure for a Cure row), or
// the same -na: the parties' healers piled up on the main tank (six Cures in two seconds) and two healers cast the same Poisona.
// Like the second-Raise guard (PickFallen raiseComing), a gate on the candidates, not a choice of action. A Cure the member
// casts on itself does not count, and below CureComingFloor % HP a Cure row is never kept off.
auto CGambitsContainer::HealComing(CSpell* PSpell, CBattleEntity* target) const -> bool
{
    if (PSpell == nullptr || target == nullptr || target->objtype == TYPE_MOB || IsRealAreaSpell(PSpell) ||
        (PSpell->getSpellFamily() != xi::SpellFamily::Cure && !PSpell->isNa()))
    {
        return false;
    }

    const bool cure = PSpell->getSpellFamily() == xi::SpellFamily::Cure;
    if (cure && target->GetHPP() < squad::alliance::CureComingFloor)
    {
        return false;
    }

    bool coming = false;
    ForOwnAlliance([&](CBattleEntity* PMember)
                   {
                       if (coming || PMember == nullptr || PMember == POwner || PMember == target || PMember->PAI == nullptr ||
                           !PMember->PAI->IsCurrentState<CMagicState>())
                       {
                           return;
                       }

                       auto* PState = static_cast<CMagicState*>(PMember->PAI->GetCurrentState());
                       auto* PCast  = PState->GetSpell();
                       coming       = PCast != nullptr && PState->target().resolve() == target &&
                                (cure ? PCast->getSpellFamily() == xi::SpellFamily::Cure : PCast->getID() == PSpell->getID());
                   });
    return coming;
}

// Why the spell a rule resolved may not be cast on its target now, or nothing:
//  - a member of another party it cannot reach (the scope asked for more than the data allows);
//  - sleep safety (squad_alliance.h): damage on a guarded sleeping monster that is not the kill target, damage over time off
//    the kill target while one sleeps within 10 yalms, an area of damage that would reach one.
auto CGambitsContainer::SpellBlocked(const Gambit_t& gambit, CSpell* PSpell, CBattleEntity* target, const AllyState& ally) -> std::optional<note::Reason>
{
    namespace al = squad::alliance;
    if (PSpell == nullptr || target == nullptr)
    {
        return std::nullopt;
    }

    if (gambit.scope_wide && !CanReachMember(PSpell, target))
    {
        return note::Reason::NotReady;
    }

    // (2026-12-14) an area sleep on an add that would also reach the fight (AreaSleepBlocked)
    if (gambit.target_selector == G_TARGET::ENEMY_ADD && AreaSleepBlocked(PSpell, target, ally))
    {
        return note::Reason::Asleep;
    }

    const bool dot = IsDotSpell(PSpell);
    if (target->objtype != TYPE_MOB || !PSpell->canTargetEnemy() || !(PSpell->dealsDamage() || dot))
    {
        return std::nullopt;
    }

    const CBattleEntity* PKill = KillTarget(ally);
    if (PKill == nullptr)
    {
        PKill = POwner->GetBattleTarget(); // (no kill order: the monster the member fights is the one to kill)
    }

    const bool isKill = target == PKill;
    const bool asleep = GuardedAsleep(target, ally);
    if (!al::DamageTargetOk(asleep, isKill))
    {
        return note::Reason::Asleep;
    }

    if (dot && !isKill && !al::DotTargetOk(asleep, isKill, SleeperInArea(target->loc.p, 10.0f, PKill, ally)))
    {
        return note::Reason::Asleep;
    }

    if (IsRealAreaSpell(PSpell) && SleeperInArea(target->loc.p, PSpell->getRadius(), PKill, ally))
    {
        return note::Reason::Asleep;
    }

    return std::nullopt;
}

// the lowest place in the tanks role among the members of the alliance that stand in this zone (the main tank's), 0 = no
// tank. A tank stands when it is alive and not weakened: a backup tank takes over by itself when the main tank falls, and
// a main tank just raised does not take the monster back until its weakness is over (owner, 2026-12-14).
auto CGambitsContainer::MainTankPlace() const -> uint32
{
    uint32 lowest = 0;
    ForOwnAlliance([&](CBattleEntity* PMember)
                   {
                       if (PMember == nullptr)
                       {
                           return;
                       }

                       const bool stands = !PMember->isDead() && PMember->loc.zone == POwner->loc.zone &&
                                           !PMember->StatusEffectContainer->HasStatusEffect(xi::StatusEffect::Weakness);
                       lowest            = squad::alliance::MainPlaceWith(lowest, PMember->GetLocalVar(squad::alliance::VarTank), stands);
                   });
    return lowest;
}

// Whom the target MAIN_TANK means: with a tanks role (ALLY_TANK), the member at the main tank's place (MainTankPlace: the lowest
// place that stands); with none, the members with the party role Tank. The condition HATE_LT_TANK asks the same. activeTank: ActiveTank
auto CGambitsContainer::IsMainTank(const CBattleEntity* PMember, const uint32 mainPlace, const uint32 activeTank) const -> bool
{
    return squad::alliance::IsTheMainTank(activeTank, PMember->id, mainPlace, PMember->GetLocalVar(squad::alliance::VarTank),
                                          InRole(PMember, squad::partyrole::Tank));
}

// (2026-12-17, the owner: the player may tank himself) the active tank of this enemy as alliance_stand.lua told it on a player of the
// alliance (S.publish: the one place that decides it); 0 = it told nothing, or that one is down or away, and the order counts.
// Only for a member of a player who uses plans
auto CGambitsContainer::ActiveTank(const CBattleEntity* PEnemy) const -> uint32
{
    namespace al = squad::alliance;
    if (!UsesPlans(POwner))
    {
        return 0;
    }

    uint32 enemy = 0;
    if (PEnemy != nullptr)
    {
        enemy = PEnemy->id;
    }

    uint32 active = 0;
    ForOwnAlliance([&](CBattleEntity* PMember)
                   {
                       if (PMember != nullptr && active == 0)
                       {
                           active = al::ActiveTankOf(enemy, PMember->GetLocalVar(al::VarActiveMob), PMember->GetLocalVar(al::VarActiveTank));
                       }
                   });
    if (active == 0)
    {
        return 0;
    }

    bool stands = false;
    ForOwnAlliance([&](CBattleEntity* PMember)
                   {
                       stands = stands || (PMember != nullptr && PMember->id == active && PMember->isAlive() && PMember->loc.zone == POwner->loc.zone);
                   });
    if (!stands)
    {
        return 0;
    }

    return active;
}

// HATE_LT_TANK: the members the target MAIN_TANK would mean now, alive and in this zone, looked for in the whole alliance (a rule's
// scope does not limit it: the tank may stand in another party; in a plain party that is the party)
auto CGambitsContainer::ActingMainTanks(const CBattleEntity* PEnemy) const -> std::vector<const CBattleEntity*>
{
    const uint32                      mainPlace  = MainTankPlace();
    const uint32                      activeTank = ActiveTank(PEnemy);
    std::vector<const CBattleEntity*> out;
    ForOwnAlliance([&](CBattleEntity* PMember)
                   {
                       if (PMember == nullptr || !PMember->isAlive() || PMember->loc.zone != POwner->loc.zone || !IsMainTank(PMember, mainPlace, activeTank) ||
                           std::ranges::find(out, PMember) != out.end())
                       {
                           return;
                       }

                       out.push_back(PMember);
                   });
    return out;
}

// The owner's hate rows on the monster it fights wait for a tank: the main tank stands (alive, in this zone), and
//  - the owner is an off tank after it, unless the two fight different monsters (an off tank that holds a second monster);
//  - or the owner is not one of the tanks, and the main tank fights the same monster: a Warrior the tanks list does not name
//    (by its job's rule "Provoke when the party has no tank", or a tank role left from an earlier list) took the monster's
//    attention off the main tank every 30 s (soak 2026-12-14).
// A weakened tank is not the main tank (MainTankPlace); it waits like an off tank while another tank stands.
// False while no member carries a place in the tanks role: a single party without "!squad role tanks", as before.
auto CGambitsContainer::HateLeftToTank(const AllyState& ally) const -> bool
{
    CBattleEntity* PMain  = nullptr;
    uint32         lowest = 0;
    ForOwnAlliance([&](CBattleEntity* PMember)
                   {
                       if (PMember == nullptr || PMember->isDead() || PMember->loc.zone != POwner->loc.zone ||
                           PMember->StatusEffectContainer->HasStatusEffect(xi::StatusEffect::Weakness))
                       {
                           return;
                       }

                       const uint32 place = PMember->GetLocalVar(squad::alliance::VarTank);
                       if (place != 0 && (lowest == 0 || place < lowest))
                       {
                           lowest = place;
                           PMain  = PMember;
                       }
                   });

    const bool weakened = POwner->StatusEffectContainer->HasStatusEffect(xi::StatusEffect::Weakness);
    if (PMain == nullptr || PMain == POwner || (ally.tank != 0 && ally.tank <= lowest && !weakened))
    {
        return false;
    }

    const auto* PMine   = POwner->GetBattleTarget();
    const auto* PTheirs = PMain->GetBattleTarget();
    if (ally.tank != 0)
    {
        return PMine == nullptr || PTheirs == nullptr || PMine == PTheirs;
    }

    return PMine != nullptr && PMine == PTheirs;
}

auto CGambitsContainer::TurnOf(const Gambit_t& gambit) const -> squad::alliance::Turn
{
    return RuleTurn(gambit);
}

// (alliances, review E2 / E3) Could this "in turn" row of the owner act on what the turn is about? Its target must be able to
// mean it: the monster the owner fights for a row on its enemy (or on itself, when the turn is about a monster), a monster
// other than that one for a row on adds, the player for a row on the player, a member inside the row's reach (its scope) for
// a row on party members. The owner must be able to use the action (not silenced for a spell, no amnesia for an ability), and
// the event must be within the action's range from where it stands (a Raise is walked to: TurnReady checks that walk).
auto CGambitsContainer::RowCanTake(const Gambit_t& gambit, const CBattleEntity* PEvent, const AllyState& ally) -> bool
{
    namespace al = squad::alliance;
    auto aim     = al::Aim::Members;
    switch (gambit.target_selector)
    {
        case G_TARGET::SELF:
        case G_TARGET::TRIGGER_TARGET_ACTION_SELF:
            aim = al::Aim::Self;
            break;
        case G_TARGET::TARGET:
        case G_TARGET::TRIGGER_SELF_ACTION_TARGET:
            aim = al::Aim::Enemy;
            break;
        case G_TARGET::ENEMY_ADD:
            aim = al::Aim::Add;
            break;
        case G_TARGET::MASTER:
            aim = al::Aim::Player;
            break;
        default:
            break;
    }

    // (only for a row on members: whom its reach means now)
    bool inReach = false;
    if (aim == al::Aim::Members && gambit.target_selector == G_TARGET::PARTY_DEAD)
    {
        if (auto* PMaster = Master(); PMaster != nullptr)
        {
            PMaster->ForParty([&](CBattleEntity* PMember)
                              {
                                  inReach = inReach || PMember == PEvent;
                              });
        }
    }
    else if (aim == al::Aim::Members)
    {
        const auto members = ScopeMembers(gambit, ally);
        inReach            = std::ranges::find(members, PEvent) != members.end();
    }

    // (a two-hour turn is about the order alone: MyTurn asks with the asking member's own target, which says nothing about
    // whom this member's row is for; al::TurnAsksAim)
    const bool aimed = al::TurnAsksAim(RuleTurn(gambit));
    if (aimed && !al::AimTakes(aim, PEvent->objtype == TYPE_MOB, POwner->GetBattleTarget() == PEvent, PEvent == Master(), inReach))
    {
        return false;
    }

    const auto& action = gambit.actions.front();
    float       range  = 0.0f;
    if (action.reaction == G_REACTION::MA)
    {
        if (POwner->StatusEffectContainer->HasStatusEffect({ xi::StatusEffect::Silence, xi::StatusEffect::Mute }))
        {
            return false;
        }

        if (const auto* PSpell = RuleSpellSample(action); PSpell != nullptr)
        {
            range = reach::SquadSpellRange(PSpell->getRange());
        }
    }
    else if (action.reaction == G_REACTION::JA)
    {
        if (POwner->StatusEffectContainer->HasStatusEffect(xi::StatusEffect::Amnesia))
        {
            return false;
        }

        if (action.select == G_SELECT::SPECIFIC)
        {
            if (const auto* PAbility = ability::GetAbility(static_cast<xi::JobAbility>(action.select_arg)); PAbility != nullptr)
            {
                range = PAbility->getRange();
            }
        }
    }

    if (!aimed || RuleTurn(gambit) == al::Turn::Raise || PEvent == POwner)
    {
        return true;
    }

    return al::InActionRange(range, distance(POwner->loc.p, PEvent->loc.p), POwner->modelHitboxSize + PEvent->modelHitboxSize);
}

// Could this member take a turn of that kind now? It can act, and one of its "in turn" rules of the kind is in play, not
// held, past its wait, able to act on what the turn is about (RowCanTake), with its spell or ability ready (MP, recast). A
// tank does not need its Provoke off recast: the next tank does not take hate because the first one's Provoke is on its
// recast; but it holds the turn only for a monster its row can take (review E3: an off tank's Provoke on an add went never
// while the main tank stood on the boss).
auto CGambitsContainer::TurnReady(const squad::alliance::Turn turn, const CBattleEntity* PEvent) -> bool
{
    namespace al = squad::alliance;
    if (PEvent == nullptr || POwner->isDead() || POwner->loc.zone != PEvent->loc.zone || POwner->StatusEffectContainer->HasPreventActionEffect())
    {
        return false;
    }

    const auto ally = ReadAlly();
    if (turn == al::Turn::Tank)
    {
        // (it only has to stand, and to be one that takes hate in turn: it has an "in turn" hate row in play. A member with
        // no such row is not in the order: before, every living member counted, and a Warrior's in-turn Provoke waited for
        // ever for a member with a lower id that had none)
        // (owner, 2026-12-14) A tank weakened after a Raise does not hold the turn: the next tank keeps it until the
        // weakness is over (MainTankPlace and HateLeftToTank leave it out the same way).
        if (POwner->StatusEffectContainer->HasStatusEffect(xi::StatusEffect::Weakness))
        {
            return false;
        }

        return std::ranges::any_of(gambits, [&](const Gambit_t& gambit)
                                   {
                                       return gambit.in_turn && !gambit.actions.empty() && RuleTurn(gambit) == turn &&
                                              al::InPlay(gambit.tactics_in, gambit.tactics_not, ally.tactics) &&
                                              !al::Held(gambit.category, ally.gates, gambit.free_two_hour, gambit.damage_two_hour) && RowCanTake(gambit, PEvent, ally);
                                   });
    }

    if (POwner->PAI->IsCurrentState<CAbilityState>() || POwner->PAI->IsCurrentState<CRangeState>() || POwner->PAI->IsCurrentState<CMagicState>() ||
        POwner->PAI->IsCurrentState<CWeaponSkillState>() || POwner->PAI->IsCurrentState<CMobSkillState>())
    {
        return false; // (in the middle of something else: the next one in the order takes this)
    }

    // (a member that rests, or one that is not in the fight for a turn on a monster, does not act on it: the next one must
    // not wait for it)
    const bool onMonster = turn == al::Turn::Stun || turn == al::Turn::Sleep;
    if (POwner->animation == xi::Animation::Healing || (onMonster && !POwner->PAI->IsEngaged()))
    {
        return false;
    }

    const auto now      = timer::now();
    const bool silenced = POwner->StatusEffectContainer->HasStatusEffect({ xi::StatusEffect::Silence, xi::StatusEffect::Mute });
    for (const auto& gambit : gambits)
    {
        if (!gambit.in_turn || gambit.actions.empty() || RuleTurn(gambit) != turn || !al::InPlay(gambit.tactics_in, gambit.tactics_not, ally.tactics) ||
            al::Held(gambit.category, ally.gates, gambit.free_two_hour, gambit.damage_two_hour) || now < gambit.last_used + std::chrono::seconds(gambit.retry_delay))
        {
            continue;
        }

        // (a rule on the monster the member fights acts on that monster only; review E2: a row on members only on a member
        // inside its reach)
        if (!RowCanTake(gambit, PEvent, ally))
        {
            continue;
        }

        const auto& action = gambit.actions.front();
        if (action.reaction == G_REACTION::MA)
        {
            if (silenced || Spells() == nullptr)
            {
                continue;
            }

            Maybe<xi::Spell> spellId = std::nullopt;
            if (action.select == G_SELECT::SPECIFIC)
            {
                // (GetAvailable looks at MP and recast only: the spell must also be one the member has, i.e. the best of
                // its family that it can cast is there)
                spellId = Spells()->GetAvailable(static_cast<xi::Spell>(action.select_arg));
                // (2026-12-14, soak S) "has it" is a look in the member's own spell lists: the family's best answered for any
                // damage spell when the family is None (blue magic), so a BLU without Head Butt set held the Stun turn
                const auto  named = static_cast<xi::Spell>(action.select_arg);
                auto*       PList = Spells();
                const auto  in    = [named](const std::vector<xi::Spell>& list) { return std::ranges::find(list, named) != list.end(); };
                if (!(in(PList->m_gaList) || in(PList->m_damageList) || in(PList->m_buffList) || in(PList->m_debuffList) || in(PList->m_healList) ||
                      in(PList->m_naList) || in(PList->m_raiseList) || in(PList->m_severeList)))
                {
                    spellId = std::nullopt;
                }
            }
            else if (action.select == G_SELECT::HIGHEST)
            {
                spellId = Spells()->GetBestAvailable(static_cast<xi::SpellFamily>(action.select_arg));
            }
            else
            {
                return true; // (a spell picked when the rule fires: counted as ready)
            }

            const CSpell* PSpell = nullptr;
            if (spellId.has_value())
            {
                PSpell = spell::GetSpell(spellId.value());
            }

            if (PSpell == nullptr)
            {
                continue;
            }

            // (a Raise is walked to: squad_fallen_target.h; anything else must reach from where the member stands)
            const float range = reach::SquadSpellRange(PSpell->getRange()) + POwner->modelHitboxSize + PEvent->modelHitboxSize;
            if (turn != al::Turn::Raise && PEvent != POwner && distance(POwner->loc.p, PEvent->loc.p) > range)
            {
                continue;
            }

            // (2026-12-14, soak S) a raiser that would not walk that far, or whose own conditions fail (MP 25 % of the Stock Raise
            // row), does not hold the Raise turn: the next one waited its 6 s patience for it
            if (turn == al::Turn::Raise)
            {
                if (distance(POwner->loc.p, PEvent->loc.p) > m_Host->FallenWalkReach())
                {
                    continue;
                }

                auto& rule = const_cast<Gambit_t&>(gambit);
                bool  all  = true;
                for (size_t group = 0; group < rule.predicate_groups.size() && all; ++group)
                {
                    all = CheckTrigger(PEvent, rule, group, rule.predicate_groups[group], true); // (review E1: no side effect on this member)
                }

                if (!all)
                {
                    continue;
                }
            }

            return true;
        }

        if (action.reaction == G_REACTION::JA && action.select == G_SELECT::SPECIFIC && m_Host->HasAbilityRecast(static_cast<uint16>(action.select_arg)))
        {
            continue;
        }

        return true;
    }

    return false;
}

// An "in turn" rule whose conditions hold for target: is this one the owner's to take? Not while another member's claim on
// it stands, and not while a member before the owner in the role's order could take it (TurnReady). A member that left it
// to another goes itself when nobody has taken it after the role's patience (squad_alliance.h PatienceMs).
auto CGambitsContainer::MyTurn(const Gambit_t& gambit, CBattleEntity* target, const timer::time_point tick) -> bool
{
    namespace al    = squad::alliance;
    const auto turn = RuleTurn(gambit);
    const auto slot = static_cast<std::size_t>(turn);
    if (turn == al::Turn::None || target == nullptr)
    {
        return true;
    }

    // what the turn is about: the monster or the fallen member; for a rule on oneself (a two-hour) the player
    CBattleEntity* PAnchor = target;
    if (target == POwner && Master() != nullptr)
    {
        PAnchor = Master();
    }

    if (PAnchor->GetLocalVar(al::ClaimUntil[slot]) > nowSeconds() && PAnchor->GetLocalVar(al::ClaimBy[slot]) != POwner->id)
    {
        m_turnWaitFor[slot] = 0;
        return false;
    }

    const uint32 myPlace = POwner->GetLocalVar(al::TurnVar[slot]);
    bool         earlier = false;
    ForOwnAlliance([&](CBattleEntity* PMember)
                   {
                       if (earlier || PMember == nullptr || PMember == POwner)
                       {
                           return;
                       }

                       auto* POther = ContainerOf(PMember);
                       if (POther != nullptr && al::GoesBefore(PMember->GetLocalVar(al::TurnVar[slot]), PMember->id, myPlace, POwner->id))
                       {
                           earlier = POther->TurnReady(turn, target);
                       }
                   });

    if (!earlier)
    {
        m_turnWaitFor[slot] = 0;
        return true;
    }

    const auto patience = al::PatienceMs(turn);
    if (patience == 0)
    {
        return false;
    }

    const auto waited = timer::count_milliseconds(tick - m_turnWaitSince[slot]);
    if (m_turnWaitFor[slot] != PAnchor->id || waited > patience + al::PatienceSlackMs)
    {
        m_turnWaitFor[slot]   = PAnchor->id;
        m_turnWaitSince[slot] = tick;
        return false;
    }

    return waited > patience;
}

// the owner took the turn: the others leave this event alone for a moment
void CGambitsContainer::ClaimTurn(const Gambit_t& gambit, CBattleEntity* target)
{
    namespace al    = squad::alliance;
    const auto turn = RuleTurn(gambit);
    const auto slot = static_cast<std::size_t>(turn);
    if (turn == al::Turn::None || target == nullptr)
    {
        return;
    }

    CBattleEntity* PAnchor = target;
    if (target == POwner && Master() != nullptr)
    {
        PAnchor = Master();
    }

    PAnchor->SetLocalVar(al::ClaimBy[slot], POwner->id);
    PAnchor->SetLocalVar(al::ClaimUntil[slot], nowSeconds() + al::ClaimSeconds(turn));
    m_turnWaitFor[slot] = 0;
}

// (alliances, 2026-12-14, the Stock sleep rows) An area sleep (Sleepga, Horde Lullaby) on an add is skipped while its area would
// reach the kill target, the monster the member or its player fights, or any monster somebody of the alliance fights: it would
// put the fight to sleep. Only where sleep safety applies (an alliance, a kill order, the sleep duty): a player's own rule in a
// single party is as before.
auto CGambitsContainer::AreaSleepBlocked(CSpell* PSpell, const CBattleEntity* target, const AllyState& ally) const -> bool
{
    namespace al = squad::alliance;
    if (PSpell == nullptr || target == nullptr || target->objtype != TYPE_MOB || !IsRealAreaSpell(PSpell) || !IsSleepSpell(PSpell))
    {
        return false;
    }

    if (ally.party == 0 && ally.kill == 0 && ally.sleep == 0)
    {
        return false;
    }

    // (a Bard's string instrument widens an area song up to twice its radius, magic_aoe.lua: the worst case is checked)
    const bool  song    = PSpell->getSpellGroup() == xi::SpellGroup::Song && POwner->GetMJob() == xi::Job::BRD;
    const float radius  = PSpell->getRadius() * (song ? 2.0f : 1.0f);
    const auto  kind    = SleepKindOf(PSpell);
    // Guard every active fight unless this kind of sleep cannot land there.
    const auto closeTo = [&](CBattleEntity* POther)
    {
        return POther != nullptr && POther != target && distance(target->loc.p, POther->loc.p) <= radius + POther->modelHitboxSize &&
               !SleepNeverLands(POther, kind);
    };

    auto* PFought = [&]() -> CBattleEntity*
    {
        if (auto* PMine = POwner->GetBattleTarget(); PMine != nullptr)
        {
            return PMine;
        }

        if (const auto* PMaster = Master(); PMaster != nullptr && PMaster->PAI->IsEngaged())
        {
            return PMaster->GetBattleTarget();
        }

        return nullptr;
    }();

    const auto around = Foes(target->loc.p, radius + 5.0f);
    const bool others = std::ranges::any_of(around, [&](CBattleEntity* PFoe)
                                            {
                                                return closeTo(PFoe) && SomebodyFights(PFoe);
                                            });
    return !al::AreaSleepOk(closeTo(KillTarget(ally)), closeTo(PFought), others);
}

// (alliances, 2026-12-14) "keep asleep <t>" (ALLY_SLEEP holds that monster's id): the only add a sleep rule may take, while it is
// awake, in the rule's reach, not the kill target, not left after resists or taken by another sleeper, and fighting the group
// (one that stands idle, or came back after it died, is not pulled by a Sleep). Asleep: its resists before do not count.
auto CGambitsContainer::KeepAsleepAdd(const float reach, const AllyState& ally) -> std::vector<CBattleEntity*>
{
    namespace al = squad::alliance;
    namespace at = squad::addtarget;
    std::vector<CBattleEntity*> out;
    const uint32                id   = al::KeepAsleepId(ally.sleep);
    auto*                       PMob = dynamic_cast<CMobEntity*>(POwner->GetEntity(static_cast<uint16>(id & 0xFFF), TYPE_MOB | TYPE_PET));
    if (PMob == nullptr || PMob->id != id || PMob->isDead() || PMob == KillTarget(ally))
    {
        return out;
    }

    const auto now   = static_cast<int64_t>(nowSeconds());
    auto&      tries = m_AddTries[PMob->id];
    if (IsAsleep(PMob))
    {
        tries = at::Tries{};
        return out;
    }

    if (distance(POwner->loc.p, PMob->loc.p) > reach + PMob->modelHitboxSize || at::BackedOff(tries, now) ||
        at::ReservedByOther(PMob->GetLocalVar(at::VarBy), PMob->GetLocalVar(at::VarUntil), POwner->id, now))
    {
        return out;
    }

    const auto foes = Foes(PMob->loc.p, 1.0f);
    if (std::ranges::find(foes, static_cast<CBattleEntity*>(PMob)) != foes.end())
    {
        out.push_back(PMob);
    }

    return out;
}

// (alliances, 2026-12-14) a sleep row's cast went on an add: the add carries the mark sleep safety reads (ALLY_SLEPT; bots.lua
// leaves such a monster for an awake one).
// (fix 5, review 3-A #3) "cannot sleep it" is no longer decided here: a try counted when a cast starts also counts interrupted
// casts and casts that land, and one caster's three tries never came together among an alliance's rotating sleepers (six
// dark Sleeps on an undead add in 95 s, no mark). gambits_member.lua M.sleepResult judges each finished cast by its result.
void CGambitsContainer::AfterSleepOnAdd(const Gambit_t& gambit, CBattleEntity* PAdd, const int64_t now)
{
    namespace al = squad::alliance;
    std::ignore  = now;
    if (PAdd == nullptr || RuleTurn(gambit) != al::Turn::Sleep)
    {
        return;
    }

    PAdd->SetLocalVar(al::VarSlept, POwner->id);
}

} // namespace gambits
