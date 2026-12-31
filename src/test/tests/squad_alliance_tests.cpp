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

// XI: Forever Offline (alliances, 2026-12-13): the rules the gambit engine applies with the alliance's state
// (map/ai/helpers/squad_alliance.h): the scope numbers, the tactics gate, the hold calls by row category, the turn order,
// the enmity margin at the cap, the sleep safety.

#include "map/ai/helpers/gambits_support.h"
#include "map/ai/helpers/squad_alliance.h"
#include "../../../modules/custom/cpp/bot_navigation.h"

#include <catch2/catch_test_macros.hpp>

#include <algorithm>
#include <chrono>
#include <cmath>
#include <string>
#include <string_view>
#include <unordered_map>

using namespace squad::alliance;

TEST_CASE("alliance: a rule without a scope stays in its own party", "[squad][alliance]")
{
    CHECK(ScopeOf(0) == Scope::Own);
    CHECK(ScopeOf(1) == Scope::Party1);
    CHECK(ScopeOf(3) == Scope::Party3);
    CHECK(ScopeOf(4) == Scope::Alliance);
    CHECK(ScopeOf(5) == Scope::Own); // (a value this engine does not know)
}

TEST_CASE("alliance: the tactics gate", "[squad][alliance]")
{
    // no gate: always in play, whatever is on (every rule before alliances)
    CHECK(InPlay(0, 0, 0));
    CHECK(InPlay(0, 0, 0xFFFFFFFF));
    // in: air (1) or cleave (2)
    CHECK_FALSE(InPlay(3, 0, 0));
    CHECK(InPlay(3, 0, 1));
    CHECK(InPlay(3, 0, 2));
    CHECK_FALSE(InPlay(3, 0, 4));
    // not: cleave
    CHECK(InPlay(0, 2, 0));
    CHECK(InPlay(0, 2, 1));
    CHECK_FALSE(InPlay(0, 2, 2));
    // in: air, not: burn (4): "not" wins
    CHECK(InPlay(1, 4, 1));
    CHECK_FALSE(InPlay(1, 4, 5));
    // the 32nd tactic
    CHECK(InPlay(0x80000000, 0, 0x80000000));
}

TEST_CASE("alliance: what each hold call stops", "[squad][alliance]")
{
    // no call: nothing is held
    for (const auto category : { Category::Other, Category::Melee, Category::Magic, Category::Hate, Category::TwoHour })
    {
        CHECK_FALSE(Held(category, 0, false));
    }

    CHECK(Held(Category::Melee, Gate::HoldMelee, false));
    CHECK_FALSE(Held(Category::Magic, Gate::HoldMelee, false));
    CHECK(Held(Category::Magic, Gate::HoldMagic, false));
    CHECK_FALSE(Held(Category::Melee, Gate::HoldMagic, false));
    CHECK(Held(Category::TwoHour, Gate::HoldTwoHour, false));
    CHECK_FALSE(Held(Category::TwoHour, Gate::HoldTwoHour, true)); // (a rule marked "fires on its own")
    CHECK_FALSE(Held(Category::TwoHour, Gate::HoldMelee | Gate::HoldMagic, false));

    // (2026-12-17) an attack order lifts them for its monster alone (id 7)
    CHECK(LiftedGates(Gate::HoldMelee | Gate::HoldMagic, 7, 7) == 0);
    CHECK(LiftedGates(Gate::HoldMelee | Gate::HoldMagic, 7, 8) == (Gate::HoldMelee | Gate::HoldMagic));
    CHECK(LiftedGates(Gate::HoldMelee, 0, 0) == Gate::HoldMelee); // (no order, no fight)
    CHECK(LiftedGates(Gate::HoldMagic | Gate::HoldTwoHour | Gate::Kiting, 7, 7) == (Gate::HoldTwoHour | Gate::Kiting));

    // hate, healing and support rows go on under every hold; a kiting member deals no damage and keeps its hate rows
    const uint32_t all = Gate::HoldMelee | Gate::HoldMagic | Gate::HoldTwoHour | Gate::Kiting;
    CHECK_FALSE(Held(Category::Hate, all, false));
    CHECK_FALSE(Held(Category::Other, all, false));
    CHECK(Held(Category::Melee, Gate::Kiting, false));
    CHECK(Held(Category::Magic, Gate::Kiting, false));
    CHECK_FALSE(Held(Category::Hate, Gate::Kiting, false));
}

TEST_CASE("alliance: the turn order", "[squad][alliance]")
{
    CHECK(GoesBefore(1, 900, 2, 100)); // by the place in the role's list
    CHECK_FALSE(GoesBefore(2, 100, 1, 900));
    CHECK(GoesBefore(3, 900, 0, 100)); // a member on the list before one that is not
    CHECK_FALSE(GoesBefore(0, 100, 3, 900));
    CHECK(GoesBefore(0, 100, 0, 900)); // nobody on a list: by id, so one member still takes each event
    CHECK_FALSE(GoesBefore(0, 900, 0, 100));
    CHECK_FALSE(GoesBefore(2, 500, 2, 500)); // never before itself

    CHECK(PatienceMs(Turn::Tank) == 0); // an off tank never takes hate because the main tank waits for its Provoke
    CHECK(PatienceMs(Turn::Stun) > 0);
    CHECK(ClaimSeconds(Turn::TwoHour) > ClaimSeconds(Turn::Stun));
    CHECK(TurnVar.size() == ClaimBy.size());
    CHECK(TurnVar.size() == ClaimUntil.size());
}

TEST_CASE("alliance: the effects of ENEMY_EFFECTS in one argument", "[squad][alliance]")
{
    constexpr uint32_t arg = 48 + (47u << 10) + (813u << 20); // Chainspell, Manafont, the highest effect id
    CHECK(EffectAt(arg, 0) == 48);
    CHECK(EffectAt(arg, 1) == 47);
    CHECK(EffectAt(arg, 2) == 813);
    CHECK(EffectAt(48, 1) == 0);
}

TEST_CASE("alliance: sleep safety", "[squad][alliance]")
{
    // damage never goes on a guarded sleeping monster, unless it is the kill target
    CHECK(DamageTargetOk(false, false));
    CHECK(DamageTargetOk(true, true));
    CHECK_FALSE(DamageTargetOk(true, false));
    // damage over time: only on the kill target while a guarded monster sleeps near
    CHECK(DotTargetOk(false, false, false));
    CHECK(DotTargetOk(false, true, true));
    CHECK_FALSE(DotTargetOk(false, false, true));
    CHECK_FALSE(DotTargetOk(true, false, false));
    CHECK(DotTargetOk(true, true, true));
}

TEST_CASE("alliance: the Stock sleep rows' vocabulary (2026-12-14)", "[squad][alliance]")
{
    // NOT_FOUGHT: nobody of the alliance is on it, and it is not the kill target
    CHECK(NotFought(false, false));
    CHECK_FALSE(NotFought(true, false));
    CHECK_FALSE(NotFought(false, true));
    CHECK_FALSE(NotFought(true, true));
    // an area sleep on an add stays clear of the kill target, the monster being fought and every monster somebody fights
    CHECK(AreaSleepOk(false, false, false));
    CHECK_FALSE(AreaSleepOk(true, false, false));
    CHECK_FALSE(AreaSleepOk(false, true, false));
    CHECK_FALSE(AreaSleepOk(false, false, true));
    // ALLY_SLEEP: 0 no duty, 1 the duty for every add (no one monster named), else "keep asleep <t>"
    CHECK(KeepAsleepId(0) == 0);
    CHECK(KeepAsleepId(1) == 0);
    CHECK(KeepAsleepId(17000002) == 17000002);
    // READYING_MS_AOE: around the monster or its target, or a cone; never one target
    CHECK_FALSE(IsAreaMove(0));
    CHECK(IsAreaMove(1));
    CHECK(IsAreaMove(2));
    CHECK(IsAreaMove(4));
    CHECK(IsAreaMove(8));
    CHECK_FALSE(IsAreaMove(5));
    CHECK_FALSE(IsAreaMove(16));
}

TEST_CASE("alliance: a spell rule on an add that also runs out of combat (2026-12-14)", "[squad][alliance]")
{
    using namespace gambits::support;
    // Enemy add, "Also out of combat", spells only: a sleeper standing back still sleeps the adds that attack the party
    CHECK(IsAddOutOfCombatRule(TargetEnemyAdd, true, 1, 1));
    CHECK_FALSE(IsAddOutOfCombatRule(TargetEnemyAdd, false, 1, 1)); // (no "Also out of combat": in a fight only, as before)
    CHECK_FALSE(IsAddOutOfCombatRule(TargetEnemyAdd, true, 1, 0));  // (a job ability: in a fight only)
    CHECK_FALSE(IsAddOutOfCombatRule(TargetParty, true, 1, 1));     // (the party's own rules: IsOutOfCombatRule decides)
    CHECK_FALSE(IsAddOutOfCombatRule(TargetEnemyAdd, true, 0, 0));
}

TEST_CASE("alliance: a Cure coming for a member low on HP does not keep another off (fix 5)", "[squad][alliance]")
{
    using namespace squad::alliance;
    CHECK(CureComingFloor == 35);
}

TEST_CASE("alliance: who the main tank is, for MAIN_TANK and HATE_LT_TANK (2026-12-14)", "[squad][alliance]")
{
    using namespace squad::alliance;
    // the tanks role: the lowest place that stands
    uint32_t lowest = 0;
    lowest          = MainPlaceWith(lowest, 2, true);
    lowest          = MainPlaceWith(lowest, 1, false); // (the main tank is dead or weakened: passed over)
    lowest          = MainPlaceWith(lowest, 3, true);
    lowest          = MainPlaceWith(lowest, 0, true); // (not a tank)
    CHECK(lowest == 2);
    CHECK(MainPlaceWith(2, 1, true) == 1);
    CHECK(MainPlaceWith(0, 0, true) == 0);
    // with a tanks role standing, only the member at that place; the party role Tank does not count then
    CHECK(MeansMainTank(2, 2, false));
    CHECK_FALSE(MeansMainTank(2, 1, true));
    CHECK_FALSE(MeansMainTank(2, 0, true));
    // a plain party with no tanks role (or none standing): the members with the party role Tank
    CHECK(MeansMainTank(0, 0, true));
    CHECK_FALSE(MeansMainTank(0, 0, false));
}

TEST_CASE("alliance: the player tanks himself (2026-12-17)", "[squad][alliance]")
{
    using namespace squad::alliance;
    constexpr uint32_t Player = 1;
    constexpr uint32_t First  = 21000001; // place 1 of the tanks order
    constexpr uint32_t Second = 21000002; // place 2
    constexpr uint32_t Dragon = 17000001;
    constexpr uint32_t Wyrm   = 17000002;

    // he holds the dragon with the role Tank: told for that monster alone, and for a member that fights nothing now
    CHECK(ActiveTankOf(Dragon, Dragon, Player) == Player);
    CHECK(ActiveTankOf(0, Dragon, Player) == Player);
    CHECK(ActiveTankOf(Wyrm, Dragon, Player) == 0);
    // nothing told (no role Tank, no plans, he fights nothing): the order
    CHECK(ActiveTankOf(Dragon, 0, 0) == 0);
    CHECK(ActiveTankOf(0, 0, 0) == 0);

    // the dragon: he is the main tank, nobody of the order is, and they are all off tanks
    CHECK(IsTheMainTank(Player, Player, 1, 0, false));
    CHECK_FALSE(IsTheMainTank(Player, First, 1, 1, true));
    CHECK_FALSE(IsTheMainTank(Player, Second, 1, 2, true));
    CHECK(IsOffTank(Player, First, 1, 1));
    CHECK(IsOffTank(Player, Second, 1, 2));
    CHECK_FALSE(IsOffTank(Player, Player, 1, 0));
    CHECK_FALSE(IsOffTank(Player, 21000003, 1, 0)); // (no tank at all)

    // the second of the order took it from him: the first leaves it to that one
    CHECK(IsTheMainTank(Second, Second, 1, 2, true));
    CHECK_FALSE(IsTheMainTank(Second, First, 1, 1, true));
    CHECK(IsOffTank(Second, First, 1, 1));

    // nothing told: exactly as before
    CHECK(IsTheMainTank(0, First, 1, 1, false));
    CHECK_FALSE(IsTheMainTank(0, Player, 1, 0, true));
    CHECK(IsTheMainTank(0, Player, 0, 0, true)); // (no tanks order: whoever has the role)
    CHECK(IsOffTank(0, Second, 1, 2));
    CHECK(IsOffTank(0, First, 2, 1)); // (weakened after a Raise)
    CHECK_FALSE(IsOffTank(0, First, 1, 1));
    CHECK_FALSE(IsOffTank(0, First, 0, 0));
}

TEST_CASE("alliance: my hate below N% of the tank's (HATE_LT_TANK, 2026-12-14)", "[squad][alliance]")
{
    using namespace squad::alliance;
    // the tank has 10000 on the monster; at 80: below 8000 goes, from 8000 on waits
    CHECK(HateBelowTank(false, true, 7999, 10000, 10000, 80));
    CHECK_FALSE(HateBelowTank(false, true, 8000, 10000, 10000, 80));
    CHECK(HateBelowTank(false, true, 0, 10000, 10000, 80)); // (nothing of its own yet: the first nuke goes)
    // the tank's own, not the highest: a Monk holds 20000, the nuker at 9000 is above 80% of the tank's 10000
    CHECK_FALSE(HateBelowTank(false, true, 9000, 10000, 20000, 80));
    CHECK(HateBelowTank(false, true, 7000, 10000, 20000, 80));
    // above the tank: HatePercent stops at 100, so "below 100" is false too
    CHECK_FALSE(HateBelowTank(false, true, 15000, 10000, 15000, 100));
    CHECK(HateBelowTank(false, true, 9999, 10000, 10000, 100));
    // the member is the tank: true, whatever the numbers
    CHECK(HateBelowTank(true, true, 30000, 0, 30000, 1));
    CHECK(HateBelowTank(true, false, 30000, 0, 30000, 1));
    // no tank stands (none named, dead, weakened): exactly HATE_LT, against the highest on the monster
    CHECK(HateBelowTank(false, false, 7999, 0, 10000, 80));
    CHECK_FALSE(HateBelowTank(false, false, 8000, 0, 10000, 80));
    CHECK_FALSE(HateBelowTank(false, false, 10000, 0, 10000, 80)); // (it holds the monster itself)
    CHECK(HateBelowTank(false, false, 0, 0, 0, 80));               // (nobody has any: as HATE_LT, 0 % is below)
    // a tank stands but has no enmity on this monster (not engaged yet, or a monster it does not fight): the rule waits
    CHECK_FALSE(HateBelowTank(false, true, 0, 0, 0, 80));
    CHECK_FALSE(HateBelowTank(false, true, 100, 0, 5000, 100));
    // at the cap both read 100 % of each other: "below 100" waits, a lower line too
    CHECK_FALSE(HateBelowTank(false, true, 60000, 60000, 60000, 100));
}

// (2026-12-17) "hold" (all damage) stops the two-hours that are damage as well
TEST_CASE("alliance: hold all and the damaging two-hours", "[squad][alliance]")
{
    const uint32_t both = Gate::HoldMelee | Gate::HoldMagic;
    CHECK(IsDamageTwoHour(17));        // Hundred Fists
    CHECK_FALSE(IsDamageTwoHour(18));  // Benediction
    CHECK(Held(Category::TwoHour, both, false, true));
    CHECK(Held(Category::TwoHour, both, true, true)); // ("fires on its own" is about "hold two-hours")
    CHECK(Held(Category::TwoHour, Gate::Kiting, false, true));
    CHECK_FALSE(Held(Category::TwoHour, both, false, false)); // (one that protects)
    CHECK_FALSE(Held(Category::TwoHour, Gate::HoldMelee, false, true));
    CHECK_FALSE(Held(Category::TwoHour, Gate::HoldMagic, false, true));
}

TEST_CASE("alliance: a large following stands in rows (2026-12-14)", "[squad][alliance]")
{
    struct P
    {
        float x = 0.0f;
        float y = 0.0f;
        float z = 0.0f;
    };

    botnav::FollowTrail<P> trail;
    trail.reset(P{}, 0.0f);
    for (int i = 1; i <= 20; ++i)
    {
        trail.update(P{ static_cast<float>(i), 0.0f, 0.0f }); // (the leader walked 20 yalms along x, then stood)
    }

    const P leader{ 20.0f, 0.0f, 0.0f };
    float   farRows = 0.0f;
    float   farLine = 0.0f;
    for (int slot = 0; slot < 18; ++slot)
    {
        farRows = std::max(farRows, std::sqrt(botnav::horizontalDistanceSquared(botnav::followRowPosition(trail, slot, 3.0f), leader)));
        farLine = std::max(farLine, std::sqrt(botnav::horizontalDistanceSquared(botnav::followPosition(trail, slot, true, 3.0f), leader)));
    }

    CHECK(farRows <= 15.0f);
    CHECK(farLine > 29.0f);
    // three columns, a row's places apart from each other
    const P a = botnav::followRowPosition(trail, 0, 3.0f);
    const P b = botnav::followRowPosition(trail, 1, 3.0f);
    const P c = botnav::followRowPosition(trail, 3, 3.0f);
    CHECK(botnav::horizontalDistanceSquared(a, b) >= 1.5f * 1.5f);
    CHECK(botnav::horizontalDistanceSquared(a, c) >= 1.5f * 1.5f);
    CHECK(botnav::FollowRowsAbove == 6);
}

TEST_CASE("alliance: another member asking does not use up a TIMER window (review E1)", "[squad][alliance]")
{
    using clock = std::chrono::steady_clock;
    std::unordered_map<std::string, clock::time_point> seen;

    const auto start = clock::time_point{} + std::chrono::hours(1);
    const auto every = std::chrono::seconds(10);

    // asked by another member first: open, and nothing is kept
    CHECK(TimerWindow(seen, std::string("raise:0:1"), start, every, true));
    CHECK(seen.empty());
    // the member's own pass then still finds it open, and starts it anew
    CHECK(TimerWindow(seen, std::string("raise:0:1"), start, every, false));
    CHECK(seen.size() == 1);
    // within the interval: shut for both, and asking does not move it
    CHECK_FALSE(TimerWindow(seen, std::string("raise:0:1"), start + std::chrono::seconds(4), every, true));
    CHECK_FALSE(TimerWindow(seen, std::string("raise:0:1"), start + std::chrono::seconds(4), every, false));
    // past it: another member asking sees it open and leaves it open for the member itself
    CHECK(TimerWindow(seen, std::string("raise:0:1"), start + std::chrono::seconds(11), every, true));
    CHECK(TimerWindow(seen, std::string("raise:0:1"), start + std::chrono::seconds(12), every, true));
    CHECK(TimerWindow(seen, std::string("raise:0:1"), start + std::chrono::seconds(12), every, false));
    // and the member's own use starts the interval again (the release's TIMER)
    CHECK_FALSE(TimerWindow(seen, std::string("raise:0:1"), start + std::chrono::seconds(13), every, false));
    CHECK(seen.at("raise:0:1") == start + std::chrono::seconds(12));
}

TEST_CASE("alliance: an earlier member holds a turn only for an event its row can take (review E2 / E3)", "[squad][alliance]")
{
    // AimTakes(aim, eventIsMonster, eventIsItsEnemy, eventIsPlayer, eventInReach)
    // E2: a party-2 raiser whose Raise row has reach Own does not hold the Raise turn for a party-1 death
    CHECK_FALSE(AimTakes(Aim::Members, false, false, false, false));
    CHECK(AimTakes(Aim::Members, false, false, false, true));
    // E3: the main tank's Provoke on the monster it fights does not hold the turn for an add the off tank wants
    CHECK_FALSE(AimTakes(Aim::Enemy, true, false, false, false));
    CHECK(AimTakes(Aim::Enemy, true, true, false, false));
    // ... nor does a hate row on itself, unless the add is the monster it fights; for the player's turn (a two-hour) it does
    CHECK_FALSE(AimTakes(Aim::Self, true, false, false, false));
    CHECK(AimTakes(Aim::Self, true, true, false, false));
    CHECK(AimTakes(Aim::Self, false, false, false, false));
    // a row on adds: any monster but the one it fights
    CHECK(AimTakes(Aim::Add, true, false, false, false));
    CHECK_FALSE(AimTakes(Aim::Add, true, true, false, false));
    CHECK_FALSE(AimTakes(Aim::Add, false, false, false, true));
    // a row on the player: the player only
    CHECK(AimTakes(Aim::Player, false, false, true, false));
    CHECK_FALSE(AimTakes(Aim::Player, false, false, false, true));

    // the action must reach the event from where the member stands (Provoke 16.5 yalms, both hitboxes)
    CHECK(InActionRange(16.5f, 17.0f, 1.0f));
    CHECK_FALSE(InActionRange(16.5f, 30.0f, 1.0f));
    CHECK(InActionRange(0.0f, 300.0f, 0.0f)); // (no range to check)
}

TEST_CASE("alliance: the two-hour order does not ask what a row is aimed at", "[squad][alliance]")
{
    // MyTurn asks an earlier member with the asking member's own target (itself for a two-hour on itself). An earlier
    // Ranger's Eagle Eye Shot (on its enemy) would never "take" that, and both two-hours went at once: the order alone counts
    CHECK_FALSE(TurnAsksAim(Turn::TwoHour));
    CHECK_FALSE(AimTakes(Aim::Enemy, false, false, false, false)); // (what the aim test would have said)
    // the turns about one monster or one fallen member keep the test
    CHECK(TurnAsksAim(Turn::Stun));
    CHECK(TurnAsksAim(Turn::Sleep));
    CHECK(TurnAsksAim(Turn::Raise));
    CHECK(TurnAsksAim(Turn::Tank));
}

TEST_CASE("alliance: a hold gives a pet back its own setting (review E4)", "[squad][alliance]")
{
    PetHold kept{};
    CHECK_FALSE(PetBack(kept, 0).has_value()); // no pet met: nothing to give back
    // the hold meets a pet whose normal attacks were off: they stay off afterwards (the release forced them on)
    kept = HoldPet(kept, 0x7001, false);
    kept = HoldPet(kept, 0x7001, false); // (the next ticks: the hold switched it off itself, the kept value stays)
    REQUIRE(PetBack(kept, 0x7001).has_value());
    CHECK_FALSE(*PetBack(kept, 0x7001));
    // a pet that was on: on again
    PetHold other{};
    other = HoldPet(other, 0x7002, true);
    other = HoldPet(other, 0x7002, false);
    CHECK(PetBack(other, 0x7002).value_or(false));
    // another pet out when the hold ends (the first one died): left as it is
    CHECK_FALSE(PetBack(other, 0x7003).has_value());
    // a pet called during the hold: its own setting when the hold met it
    other = HoldPet(other, 0x7003, false);
    CHECK_FALSE(PetBack(other, 0x7003).value_or(true));
}
