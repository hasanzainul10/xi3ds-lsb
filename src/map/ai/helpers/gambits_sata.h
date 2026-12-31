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

#include <cstdint>

// XI: Forever Offline (2026-11-23): a squad thief whose Rule Set uses Sneak Attack / Trick Attack before its weapon skill.
//
// Reported: Sneak Attack went up, but an ordinary swing often used it before the weapon skill did. Two causes:
//   1. The ability was used while the weapon skill could not go (a closer waiting for a skillchain window, Open waiting
//      for a partner, a TP threshold above the rule's own), so the next swing took it.
//   2. After the ability, the weapon skill waited for the rules' next 2-3 s evaluation instead of the first tick on which
//      the mate could act again.
// This file holds the decisions, free of engine types so they can be unit tested on their own
// (src/test/tests/gambits_sata_tests.cpp). gambits_container.cpp applies them only to squad mates whose Rule Set asks for
// it (SQUAD_SATA_MANAGED / SQUAD_SATA_WSHOLD, set by squad_jobs.lua J.analyse); every other trust and every player is
// unchanged.
namespace gambits::sata
{

// How long after a paired Sneak/Trick Attack the weapon skill is tried on every tick instead of on the rules' cadence.
// The ability itself keeps the mate busy for its animation (2 s for both, sql/abilities.sql animationTime); the rest is
// room for a tick or two. Afterwards everything is as before.
constexpr uint32_t FollowUpWindowMs = 4000;

// May a managed Sneak/Trick Attack rule prepare (ask for the position) or use its ability now?
//   paired       the Rule Set pairs it with the weapon skill (a TP condition on the rule: SQUAD_SATA_WSHOLD) and the mate
//                has weapon skill TP (1000+); below that no weapon skill is possible and the ability is used on its own
//   wsWouldFire  the weapon skill would go now if it were not held for the ability: the same triggers, choice and range
//                (gambits_container.cpp asks the real path, TryTrustSkill, in dry-run mode)
// A rule without a TP condition is a stand-alone Sneak/Trick Attack and is never held back.
inline auto MayPrepare(const bool paired, const bool wsWouldFire) -> bool
{
    return !paired || wsWouldFire;
}

// After a paired Sneak/Trick Attack was used: what the next tick does about the weapon skill.
enum class FollowUp
{
    None,           // nothing pending: the rules' usual cadence
    Wait,           // still in the ability (or another action): try again next tick
    TryWeaponSkill, // the effect is on and the mate is free: try the weapon skill now
    Expire,         // over (window passed, the effect is gone, TP gone): back to the usual cadence
};

// pending: a paired ability was used and its window has not been cleared; expired: the window has passed;
// busy: the mate is in an ability, spell, ranged, weapon skill or mob skill state, or cannot act (stun, sleep: the
// inactive state); hasEffect: Sneak or Trick Attack is on
// the mate; tp: its TP now.
inline auto NextFollowUp(const bool pending, const bool expired, const bool busy, const bool hasEffect, const uint16_t tp) -> FollowUp
{
    if (!pending)
    {
        return FollowUp::None;
    }

    if (expired)
    {
        return FollowUp::Expire;
    }

    if (busy)
    {
        return FollowUp::Wait; // (the effect is applied when the ability starts; the mate stays busy for its animation)
    }

    if (!hasEffect || tp < 1000)
    {
        return FollowUp::Expire; // a swing or the weapon skill used it, it was paralyzed, or TP was lost
    }

    return FollowUp::TryWeaponSkill;
}

// ---------------------------------------------------------------- (option B) Sneak/Trick Attack before a skillchain close
// A mate whose weapon skill settings close (Close, Open + Close, the engine's closer triggers) can only use its weapon skill
// once another member's opening has made a window. The window opens 3 s after the opening lands and ends with the opening's
// effect (10 s: battleutils GetSkillChainEffect); the close is judged when the weapon skill starts (its state's first
// update). The close always comes first: Sneak/Trick Attack is only fitted in when the close still lands with a safety
// margin, and never by waiting for the thief to get into position. All times in milliseconds since the opening landed.
constexpr int64_t CloseWindowDelayMs = 3000; // battleutils: a close counts once the opening is older than 3 s
constexpr int64_t CloseSafetyMarginMs = 2000; // the close must be due at least this long before the window ends (the user)
// From the ability's use to the weapon skill starting, beyond the animation: two map ticks of 400 ms. The ability state acts
// on its first update after it was entered and ends on the first update after its animation (ability_state.cpp: both
// "tick >"), and the controller runs before the state loop (ai_container.cpp), so the follow-up's weapon skill starts one
// to two ticks after the animation. Measured on DEV (2026-11-23, diagnostics): 2.40-2.80 s from the use to the weapon skill.
// (Was 500 = one tick: a use at the old latest point could start the close at ~8.3 s.) Timing is not guaranteed under
// heavy server load: these are map-tick bounds, not wall-clock guarantees.
constexpr int64_t WsLatencyMs         = 800;
constexpr int64_t EarlyAnimEndMs      = 0;    // the ability ends after the window opens: no swings between its end and the window
constexpr int64_t MaxPassGapMs        = 3600; // the rules' cadence: 2-3 s plus up to 600 ms party-position offset (Tick)

enum class CloseSa
{
    Prepare, // too early to use it (it would wear off on swings before the window): ask for the position only
    Use,     // use it now: it ends about when the window opens or later, and the close still lands with the margin
    TooLate, // the close would no longer land with the margin after the ability: close without it
};

// sinceOpening: now minus the moment the opening landed; effectMs: the opening's duration; animMs: the ability's animation
// (sql/abilities.sql animationTime, 2000 for Sneak Attack and Trick Attack)
inline auto CloserSaStep(const int64_t sinceOpening, const int64_t effectMs, const int64_t animMs) -> CloseSa
{
    const int64_t latestUse   = effectMs - CloseSafetyMarginMs - WsLatencyMs - animMs;
    const int64_t earliestUse = CloseWindowDelayMs - animMs - EarlyAnimEndMs;
    if (sinceOpening < 0 || sinceOpening >= effectMs || sinceOpening > latestUse)
    {
        return CloseSa::TooLate;
    }

    return sinceOpening < earliestUse ? CloseSa::Prepare : CloseSa::Use;
}

// The window is open, the thief is in position for its ability, and the close is due now: may the weapon skill wait this
// one rules pass so the ability goes first? Only if, even when the ability does not go in that pass (another rule acted,
// it failed), the close on the next pass still lands with the margin. Asked once per opening (gambits_container.cpp).
inline auto MayHoldOpenWindow(const int64_t sinceOpening, const int64_t effectMs, const int64_t animMs) -> bool
{
    if (sinceOpening < CloseWindowDelayMs || sinceOpening >= effectMs)
    {
        return false; // (no window yet: nothing is held for it; window over: nothing to hold)
    }

    const int64_t remaining = effectMs - sinceOpening;
    const int64_t needed    = (MaxPassGapMs > animMs + WsLatencyMs ? MaxPassGapMs : animMs + WsLatencyMs) + CloseSafetyMarginMs;
    return remaining >= needed;
}

// ---------------------------------------------------------------- (2026-12-14, Discord Jaymz) weapon skills by rules
// "She closes without Sneak Attack though it is up": with weapon skills by rules the mate was never counted as a closer, so its
// weapon skill rule went alone the moment the window opened, a tick after the same rule had asked for the ability. The rule says
// Sneak Attack first, so here the weapon skill waits for the ability that was asked for, while the close still lands with the
// safety margin after it (CloserSaStep Use: to 5.2 s); then it goes alone. The rules look again every RuleHoldPassMs meanwhile.
//   requested  the ability was asked for this same opening and the squad has not dropped the request
//   blocked    the squad refuses requests now (it could not place the mate)
constexpr int64_t RuleHoldPassMs = 400;

inline auto RuleCloseWaits(const bool byRules, const bool requested, const bool blocked, const int64_t sinceOpening, const int64_t effectMs,
                           const int64_t animMs) -> bool
{
    return byRules && requested && !blocked && sinceOpening >= CloseWindowDelayMs && CloserSaStep(sinceOpening, effectMs, animMs) == CloseSa::Use;
}

// The rules run every 2-3 s: the first look at a window could be 3 s late, too late for the ability. One pass at once when the
// window opens (asked: it had that pass already).
inline auto RuleClosePassDue(const bool paired, const bool asked, const uint16_t tp, const int64_t sinceOpening, const int64_t effectMs) -> bool
{
    return paired && !asked && tp >= 1000 && sinceOpening > CloseWindowDelayMs && sinceOpening < effectMs;
}

// ---------------------------------------------------------------- (2026-11-23, final batch, from the DEV diagnostics)
// I-B. A request the rule's own gate made for THIS opening (rules pass, CloserSaStep not TooLate, no earlier rule acted on
// that pass) is completed on the tick the squad reports the thief in position, instead of waiting 2-3 s for the next rules
// pass (DEV log: READY at 3.2-3.6 s, next pass at 4.8-6.0 s, past the 4.4 s hold: the close went without it). It is the
// rule's action being finished, not a new rule: everything the use needs is checked again here.
//   authorized   the request is the one the rule made for the opening now on the target (same opening, same ability)
//   ready        the squad says the position is right for that ability (SQUAD_SATA_READY)
//   eligible     still paired (managed + TP condition), 1000+ TP, the target alive and still the one fought
//   effectOn     Sneak/Trick Attack already on (nothing to do); onRecast the ability is on recast
//   locked       busy with another action, or unable to act (stun, sleep ...)
//   followUp     a paired ability was already used (its weapon skill is pending): never a second activation
//   step         CloserSaStep now: only Use (the close still lands with the margin after it); otherwise the close goes alone
inline auto UseWhenReady(const bool authorized, const bool ready, const bool eligible, const bool effectOn, const bool onRecast, const bool locked,
                         const bool followUp, const CloseSa step) -> bool
{
    return authorized && ready && eligible && !effectOn && !onRecast && !locked && !followUp && step == CloseSa::Use;
}

// I-C. The weapon skill after a paired Sneak/Trick Attack may start on the tick the ability's animation is over, before the
// attack state resumes: the state loop resumes it and lets it swing in that same tick, which used the effect before the
// weapon skill on DEV. Only that last tick (not earlier: the animation is never cut short) and only when the ability has
// acted and its effect is on. msSinceUse counts from a moment at or after the state was entered, so this is never earlier
// than the engine's own end (ability_state.cpp: tick > entry + cast + animation).
inline auto AbilityEndsThisTick(const bool pairedAbilityState, const bool completed, const bool effectOn, const int64_t msSinceUse, const int64_t castMs,
                                const int64_t animMs) -> bool
{
    return pairedAbilityState && completed && effectOn && msSinceUse > castMs + animMs;
}

// I-C fallback. The follow-up ends because the effect is not there (the ability was paralyzed, or a hit used it): the weapon
// skill is tried at once instead of on the next 2-3 s rules pass. Needed with I-B: a use near the latest point (5.2 s) that
// fails would otherwise leave the close to a pass up to 3.6 s later, past the 2 s margin. Only inside the follow-up's own
// window, when the mate is free and has the TP; if the weapon skill cannot go, the rules pass closes as before.
inline auto CloseAfterLostEffect(const bool expired, const bool locked, const bool hasEffect, const uint16_t tp) -> bool
{
    return !expired && !locked && !hasEffect && tp >= 1000;
}

// R. The closing weapon skill went without the requested ability: the request is withdrawn (no backoff), so the squad does not
// keep the thief flanking and then time the request out into its 10 s backoff (DEV log: 4 times). Only the request the rule
// made for this same opening, only when the thief was in position (the position worked; only the time ran out) and the effect
// is not on. A request that never got its position is left to the squad's timeout and backoff, as before (a real failure).
inline auto WithdrawAfterWeaponSkill(const bool managed, const uint32_t pending, const uint32_t requestedFor, const bool sameOpening, const uint32_t ready,
                                     const bool effectOn) -> bool
{
    return managed && pending != 0 && pending == requestedFor && sameOpening && ready == pending && !effectOn;
}

// (2026-12-14) near enough for a position-free Sneak/Trick Attack: 4 yalms, or as far as the mate's swing reaches when that is
// more (squad_jobs.lua J.inSwingReach). A character stands at the enemy's hitbox + 0.8 yalms: 4.0 and more from a large monster.
inline auto InSwingReach(const float distance, const float meleeRange) -> bool
{
    return distance < 4.0f || distance <= meleeRange;
}

// ---------------------------------------------------------------- (2026-12-08, Discord Tetsu / the owner) SA + TA together
// Sneak Attack AND Trick Attack before the weapon skill. After the first paired ability, on the tick its animation is over
// (the tick the weapon skill would otherwise start), the OTHER of the two is used when it can be; the weapon skill follows
// it the same way. One try per weapon skill; when it cannot go, the weapon skill goes with the one effect, as before.
//   positionFree   a squad mate with main.SQUAD_POSITION_FREE_ABILITIES (with the era's positions the two places differ:
//                  behind the enemy, behind the tank - no stacking there)
//   tried          the second ability was already tried for this weapon skill
//   closerOpening  a skillchain opening this mate closes is on the target: the close comes first, one ability at most
//                  (2026-12-14: with weapon skills by rules only when the second one no longer fits: StackLeavesClose)
//   otherEffectOn  the other ability's effect is already on; otherKnown the mate has it at its level; otherOnRecast
//   otherRuleHolds a rule of the mate's set that uses the other ability has its conditions met now
//   inReach        in melee reach of the enemy (InSwingReach; and, for Trick Attack, the enemy is fighting someone)
inline auto MayStack(const bool positionFree, const bool tried, const bool closerOpening, const bool otherEffectOn, const bool otherKnown,
                     const bool otherOnRecast, const bool otherRuleHolds, const bool inReach, const uint16_t tp) -> bool
{
    return positionFree && !tried && !closerOpening && !otherEffectOn && otherKnown && !otherOnRecast && otherRuleHolds && inReach && tp >= 1000;
}

// (2026-12-14, the owner: a player uses two abilities much faster, "but not too fast") a character's second ability need not wait
// for the first one's whole animation: the server lets a player go on as soon as the first has acted. Never sooner than
// StackMinGapMs after the first was used, so the two are always apart (0.8 s with map ticks of 400 ms). The weapon skill
// still waits for the last ability's animation (AbilityEndsThisTick).
//   character     a character (New mate or bot); a Trust keeps the whole animation
//   completed     the first ability has acted; effectOn its effect is on (paralyzed: nothing to add to)
constexpr int64_t StackMinGapMs = 700;

inline auto StackDue(const bool character, const bool pairedAbilityState, const bool completed, const bool effectOn, const int64_t msSinceUse) -> bool
{
    return character && pairedAbilityState && completed && effectOn && msSinceUse >= StackMinGapMs;
}

// (2026-12-14) weapon skills by rules: the second ability still fits before the close, with the same safety margin after it
inline auto StackLeavesClose(const bool byRules, const int64_t sinceOpening, const int64_t effectMs, const int64_t animMs) -> bool
{
    return byRules && CloserSaStep(sinceOpening, effectMs, animMs) == CloseSa::Use;
}

// The mate's normal attacks are paused from the paired ability's use until the weapon skill has gone (or the follow-up
// ended), so a swing cannot use the effect up before the weapon skill. Never longer than this, whatever happens: two
// abilities (2 s animation each) plus the ticks between and after them.
constexpr uint32_t AttackPauseMs = 6500;

// paused: the pause is on; followUp: a paired ability's weapon skill is still pending; pastLimit: AttackPauseMs is over
inline auto AttackPauseOver(const bool paused, const bool followUp, const bool pastLimit) -> bool
{
    return paused && (!followUp || pastLimit);
}

// XI: Forever Offline (2026-12-21, Discord Jaymz "SATA WS": "SA > TA > auto > WS", about 1 s) the weapon skill has been asked
// for, but asking is not starting: a character's request can be reported as used before its state is entered. Until it has
// started, or the effect is gone (used or worn off), the pause stays. waiting: asked for and not seen starting yet;
// started: the weapon skill state is the current one; effectOn: Sneak or Trick Attack is on the mate.
inline auto WeaponSkillAwaitOver(const bool waiting, const bool started, const bool effectOn) -> bool
{
    return waiting && (started || !effectOn);
}

// XI: Forever Offline (2026-12-21, Discord Jaymz "/ra gambit steps on ws gambit": Sneak Attack, then a ranged attack rule, then the
// weapon skill) while Sneak or Trick Attack is on and its weapon skill is pending (or asked for and not started), no rule acts but
// the weapon skill rows and the support rules (cures, status cures, buffs): nothing else may come in between or use the effect.
// pending: a paired ability's weapon skill is pending or asked for; effectOn: Sneak or Trick Attack is on the mate, or the ability
// was just used by a rule above on the same pass (its effect lands with its state: a ranged attack row started together with it).
// weaponSkillRule: a weapon skill row, counted only once the effect is on (before that the follow-up starts the weapon skill).
inline auto OtherRulesWait(const bool pending, const bool effectOn, const bool supportRule, const bool weaponSkillRule) -> bool
{
    return pending && effectOn && !supportRule && !weaponSkillRule;
}

} // namespace gambits::sata
